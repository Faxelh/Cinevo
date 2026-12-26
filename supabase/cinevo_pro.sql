-- Cinevo Pro : comptes et amis. Tout est dans le schéma « cinevo », que l'API ne montre pas.
-- Les apps n'ont qu'une porte : public.cinevo(op, args), réservée aux personnes connectées.
create schema if not exists cinevo;
revoke all on schema cinevo from public, anon;
grant usage on schema cinevo to authenticated;

create table cinevo.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  handle text not null unique check (handle ~ '^[a-z0-9_.]{3,24}$'),
  name text not null check (char_length(name) between 1 and 40),
  bio text not null default '' check (char_length(bio) <= 160),
  avatar text not null default '' check (char_length(avatar) <= 24000 and avatar ~ '^[A-Za-z0-9+/=]*$'),
  share_activity boolean not null default false,
  suspended boolean not null default false,
  created_at timestamptz not null default now()
);
create table cinevo.friendships (
  requester uuid not null references cinevo.profiles(id) on delete cascade,
  addressee uuid not null references cinevo.profiles(id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (requester, addressee),
  check (requester <> addressee)
);
create unique index friendships_pair on cinevo.friendships (least(requester, addressee), greatest(requester, addressee));
create index friendships_addressee on cinevo.friendships (addressee);
create table cinevo.blocks (
  blocker uuid not null references cinevo.profiles(id) on delete cascade,
  blocked uuid not null references cinevo.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked)
);
create index blocks_blocked on cinevo.blocks (blocked);
create table cinevo.posts (
  id bigint generated always as identity primary key,
  author uuid not null references cinevo.profiles(id) on delete cascade,
  kind text not null check (kind in ('review', 'activity')),
  title text not null check (char_length(title) between 1 and 160),
  video boolean not null default true,
  stars smallint not null default 0 check (stars between 0 and 5),
  body text not null default '' check (char_length(body) <= 500),
  created_at timestamptz not null default now(),
  unique (author, kind, title)
);
create index posts_author_date on cinevo.posts (author, created_at desc);
create table cinevo.reports (
  id bigint generated always as identity primary key,
  reporter uuid references cinevo.profiles(id) on delete set null,
  target uuid references cinevo.profiles(id) on delete cascade,
  post bigint references cinevo.posts(id) on delete cascade,
  reason text not null default '' check (char_length(reason) <= 300),
  created_at timestamptz not null default now(),
  unique nulls not distinct (reporter, target, post)
);
create index reports_target on cinevo.reports (target);
create index reports_post on cinevo.reports (post);

-- Aucune règle d'accès direct : même exposées par erreur, ces tables ne montreraient rien.
alter table cinevo.profiles enable row level security;
alter table cinevo.friendships enable row level security;
alter table cinevo.blocks enable row level security;
alter table cinevo.posts enable row level security;
alter table cinevo.reports enable row level security;
revoke all on all tables in schema cinevo from public, anon, authenticated;

create function cinevo.card(p cinevo.profiles) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle, 'name', p.name, 'bio', p.bio, 'avatar', p.avatar)
$$;

create function cinevo.call(op text, args jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  mine cinevo.profiles;
  other uuid;
  found_ jsonb;
  n int;
  word text;
begin
  if me is null or coalesce((select auth.jwt() ->> 'is_anonymous')::boolean, false) then
    return jsonb_build_object('error', 'connexion');
  end if;
  args := coalesce(args, '{}'::jsonb);
  select * into mine from cinevo.profiles where id = me;

  if op = 'me' then
    return jsonb_build_object('profile', case when mine.id is null then null else cinevo.card(mine) || jsonb_build_object('share_activity', mine.share_activity) end,
      'requests', (select count(*) from cinevo.friendships where addressee = me and not accepted));
  elsif op = 'save_profile' then
    word := lower(trim(both ' @' from coalesce(args ->> 'handle', '')));
    if word !~ '^[a-z0-9_.]{3,24}$' then return jsonb_build_object('error', 'pseudo_invalide'); end if;
    if exists (select 1 from cinevo.profiles where handle = word and id <> me) then return jsonb_build_object('error', 'pseudo_pris'); end if;
    begin
      insert into cinevo.profiles (id, handle, name, bio, avatar, share_activity)
      values (me, word, left(coalesce(nullif(trim(args ->> 'name'), ''), word), 40), left(coalesce(trim(args ->> 'bio'), ''), 160),
              coalesce(args ->> 'avatar', ''), coalesce((args ->> 'share_activity')::boolean, false))
      on conflict (id) do update set handle = excluded.handle, name = excluded.name, bio = excluded.bio,
        avatar = case when args ? 'avatar' then excluded.avatar else cinevo.profiles.avatar end,
        share_activity = case when args ? 'share_activity' then excluded.share_activity else cinevo.profiles.share_activity end;
    exception when unique_violation then return jsonb_build_object('error', 'pseudo_pris');
              when check_violation then return jsonb_build_object('error', 'profil_invalide');
    end;
    if (args ->> 'share_activity') = 'false' then delete from cinevo.posts where author = me and kind = 'activity'; end if;
    return cinevo.call('me', '{}');
  elsif op = 'delete' then
    delete from cinevo.profiles where id = me;
    -- Compte créé par Cinevo et jamais utilisé dans TransferBox : il disparaît en entier. Sinon il reste pour TransferBox.
    if exists (select 1 from auth.users where id = me and raw_user_meta_data ->> 'app' = 'cinevo')
       and not exists (select 1 from public.transfers where user_id = me) then
      delete from auth.users where id = me;
      return jsonb_build_object('account', 'deleted');
    end if;
    return jsonb_build_object('account', 'kept');
  end if;

  if mine.id is null then return jsonb_build_object('error', 'profil'); end if;
  if mine.suspended then return jsonb_build_object('error', 'suspendu'); end if;
  if args ->> 'id' ~ '^[0-9a-f-]{36}$' then other := (args ->> 'id')::uuid; end if;

  if op = 'search' then
    word := lower(trim(both ' @' from coalesce(args ->> 'q', '')));
    if char_length(word) < 3 then return jsonb_build_object('people', '[]'::jsonb); end if;
    word := replace(replace(replace(word, '\', '\\'), '%', '\%'), '_', '\_');
    select coalesce(jsonb_agg(cinevo.card(p) || jsonb_build_object('link',
      (select case when f.accepted then 'friend' when f.requester = me then 'asked' else 'asks' end
         from cinevo.friendships f where me in (f.requester, f.addressee) and p.id in (f.requester, f.addressee)))), '[]') into found_
    from (select q.* from cinevo.profiles q where q.handle like word || '%' and q.id <> me and not q.suspended
            and not exists (select 1 from cinevo.blocks b where (b.blocker = me and b.blocked = q.id) or (b.blocker = q.id and b.blocked = me))
          order by q.handle limit 10) q join cinevo.profiles p on p.id = q.id;
    return jsonb_build_object('people', found_);
  elsif op = 'friends' then
    return jsonb_build_object(
      'friends', (select coalesce(jsonb_agg(cinevo.card(p) order by p.name), '[]') from cinevo.friendships f join cinevo.profiles p
                    on p.id = case when f.requester = me then f.addressee else f.requester end where me in (f.requester, f.addressee) and f.accepted),
      'incoming', (select coalesce(jsonb_agg(cinevo.card(p) order by f.created_at desc), '[]') from cinevo.friendships f join cinevo.profiles p on p.id = f.requester where f.addressee = me and not f.accepted),
      'outgoing', (select coalesce(jsonb_agg(cinevo.card(p) order by f.created_at desc), '[]') from cinevo.friendships f join cinevo.profiles p on p.id = f.addressee where f.requester = me and not f.accepted),
      'blocked', (select coalesce(jsonb_agg(cinevo.card(p) order by p.name), '[]') from cinevo.blocks b join cinevo.profiles p on p.id = b.blocked where b.blocker = me));
  elsif op = 'feed' then
    select coalesce(jsonb_agg(row_ order by (row_ ->> 'date')::bigint desc), '[]') into found_ from (
      select jsonb_build_object('id', s.id, 'kind', s.kind, 'title', s.title, 'video', s.video, 'stars', s.stars, 'text', s.body,
             'date', extract(epoch from s.created_at)::bigint, 'mine', s.author = me, 'author', cinevo.card(p)) row_
      from cinevo.posts s join cinevo.profiles p on p.id = s.author
      where (s.author = me or exists (select 1 from cinevo.friendships f where f.accepted and me in (f.requester, f.addressee) and s.author in (f.requester, f.addressee)))
        and not p.suspended
        and (s.author = me or (select count(*) from cinevo.reports r where r.post = s.id) < 3)
        and s.created_at < coalesce(to_timestamp((args ->> 'before')::double precision), 'infinity')
      order by s.created_at desc limit 40) t;
    return jsonb_build_object('posts', found_);
  elsif op = 'post' then
    if (select count(*) from cinevo.posts where author = me and created_at > now() - interval '1 day') >= 60 then return jsonb_build_object('error', 'trop'); end if;
    if args ->> 'kind' = 'activity' and not mine.share_activity then return jsonb_build_object('error', 'activite_privee'); end if;
    begin
      insert into cinevo.posts (author, kind, title, video, stars, body)
      values (me, coalesce(args ->> 'kind', 'review'), left(trim(args ->> 'title'), 160), coalesce((args ->> 'video')::boolean, true),
              coalesce((args ->> 'stars')::int, 0), left(trim(coalesce(args ->> 'text', '')), 500))
      on conflict (author, kind, title) do update set video = excluded.video, stars = excluded.stars, body = excluded.body, created_at = now();
    exception when check_violation or not_null_violation or invalid_text_representation then return jsonb_build_object('error', 'avis_invalide');
    end;
    return jsonb_build_object('ok', true);
  elsif op = 'unpost' then
    delete from cinevo.posts where author = me and id = (args ->> 'post')::bigint;
    return jsonb_build_object('ok', true);
  end if;

  if other is null or other = me or not exists (select 1 from cinevo.profiles where id = other) then return jsonb_build_object('error', 'introuvable'); end if;
  if op = 'ask' then
    if exists (select 1 from cinevo.blocks where (blocker = me and blocked = other) or (blocker = other and blocked = me)) then return jsonb_build_object('error', 'introuvable'); end if;
    update cinevo.friendships set accepted = true where requester = other and addressee = me;
    get diagnostics n = row_count;
    if n = 0 then
      if (select count(*) from cinevo.friendships where requester = me and not accepted) >= 50 then return jsonb_build_object('error', 'trop'); end if;
      insert into cinevo.friendships (requester, addressee) values (me, other) on conflict do nothing;
    end if;
  elsif op = 'accept' then
    update cinevo.friendships set accepted = true where requester = other and addressee = me;
  elsif op = 'remove' then
    delete from cinevo.friendships where me in (requester, addressee) and other in (requester, addressee);
  elsif op = 'block' then
    delete from cinevo.friendships where me in (requester, addressee) and other in (requester, addressee);
    insert into cinevo.blocks (blocker, blocked) values (me, other) on conflict do nothing;
  elsif op = 'unblock' then
    delete from cinevo.blocks where blocker = me and blocked = other;
  elsif op = 'report' then
    if (select count(*) from cinevo.reports where reporter = me and created_at > now() - interval '1 day') >= 20 then return jsonb_build_object('error', 'trop'); end if;
    insert into cinevo.reports (reporter, target, post, reason)
    values (me, other, (select id from cinevo.posts where author = other and id = nullif(args ->> 'post', '')::bigint), left(coalesce(args ->> 'reason', ''), 300))
    on conflict do nothing;
  else
    return jsonb_build_object('error', 'operation');
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on all functions in schema cinevo from public, anon, authenticated;
grant execute on function cinevo.call(text, jsonb) to authenticated;

create function public.cinevo(op text, args jsonb default '{}'::jsonb) returns jsonb
language sql security invoker set search_path = '' as $$ select cinevo.call(op, args) $$;
revoke all on function public.cinevo(text, jsonb) from public, anon;
grant execute on function public.cinevo(text, jsonb) to authenticated;
