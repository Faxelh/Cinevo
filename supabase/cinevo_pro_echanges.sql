-- Cinevo Pro : réactions et réponses aux avis, titres conseillés à un ami, humeur du moment, sondages et classement de la semaine.
-- Tout passe par cinevo.echanges(), réservé aux amis acceptés ; aucune table n'est lisible directement.
create table cinevo.reactions (
  post bigint not null references cinevo.posts(id) on delete cascade,
  author uuid not null references cinevo.profiles(id) on delete cascade,
  kind text not null check (kind in ('love', 'fire', 'clap', 'laugh', 'wow')),
  created_at timestamptz not null default now(),
  primary key (post, author)
);
create index reactions_author on cinevo.reactions (author);

create table cinevo.suggestions (
  id bigint generated always as identity primary key,
  sender uuid not null references cinevo.profiles(id) on delete cascade,
  recipient uuid not null references cinevo.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 160),
  video boolean not null default false,
  note text not null default '' check (char_length(note) <= 140),
  created_at timestamptz not null default now(),
  check (sender <> recipient),
  unique (sender, recipient, title)
);
create index suggestions_recipient on cinevo.suggestions (recipient, created_at desc);

create table cinevo.moods (
  author uuid primary key references cinevo.profiles(id) on delete cascade,
  emoji text not null check (char_length(emoji) between 1 and 8),
  body text not null default '' check (char_length(body) <= 60),
  created_at timestamptz not null default now()
);
create table cinevo.comments (
  id bigint generated always as identity primary key,
  post bigint not null references cinevo.posts(id) on delete cascade,
  author uuid not null references cinevo.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 300),
  created_at timestamptz not null default now()
);
create index comments_post on cinevo.comments (post, created_at);
create index comments_author on cinevo.comments (author, created_at desc);
create table cinevo.polls (
  id bigint generated always as identity primary key,
  author uuid not null references cinevo.profiles(id) on delete cascade,
  question text not null check (char_length(question) between 1 and 120),
  options text[] not null check (cardinality(options) between 2 and 4),
  created_at timestamptz not null default now()
);
create index polls_author on cinevo.polls (author, created_at desc);
create table cinevo.votes (
  poll bigint not null references cinevo.polls(id) on delete cascade,
  author uuid not null references cinevo.profiles(id) on delete cascade,
  choice smallint not null check (choice between 0 and 3),
  created_at timestamptz not null default now(),
  primary key (poll, author)
);
create index votes_author on cinevo.votes (author);
alter table cinevo.polls enable row level security;
alter table cinevo.votes enable row level security;
alter table cinevo.comments enable row level security;
alter table cinevo.reactions enable row level security;
alter table cinevo.suggestions enable row level security;
alter table cinevo.moods enable row level security;
revoke all on cinevo.reactions, cinevo.suggestions, cinevo.moods, cinevo.comments, cinevo.polls, cinevo.votes from public, anon, authenticated;

-- Amis acceptés, sans compte suspendu.
create function cinevo.friends_of(me uuid) returns setof uuid language sql stable set search_path = '' as $$
  select p.id from cinevo.friendships f join cinevo.profiles p on p.id = case when f.requester = me then f.addressee else f.requester end
  where f.accepted and me in (f.requester, f.addressee) and not p.suspended
$$;

create function cinevo.echanges(op text, args jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  mine cinevo.profiles;
  other uuid;
  target bigint;
begin
  if me is null or coalesce((select auth.jwt() ->> 'is_anonymous')::boolean, false) then
    return jsonb_build_object('error', 'connexion');
  end if;
  args := coalesce(args, '{}'::jsonb);
  select * into mine from cinevo.profiles where id = me;
  if mine.id is null then return jsonb_build_object('error', 'profil'); end if;
  if mine.suspended then return jsonb_build_object('error', 'suspendu'); end if;
  if args ->> 'id' ~ '^[0-9a-f-]{36}$' then other := (args ->> 'id')::uuid; end if;
  if args ->> 'item' ~ '^[0-9]{1,15}$' then target := (args ->> 'item')::bigint; end if;

  if op = 'social' then
    return jsonb_build_object(
      'reactions', coalesce((select jsonb_object_agg(post, summary) from (
          select r.post, jsonb_build_object('counts', jsonb_object_agg(r.kind, r.n), 'mine', max(r.mine)) summary from (
            select x.post, x.kind, count(*) n, max(x.kind) filter (where x.author = me) mine
            from cinevo.reactions x join cinevo.posts s on s.id = x.post
            where (s.author = me or s.author in (select cinevo.friends_of(me)))
              -- Seulement les réactions de ses propres amis : un inconnu ne se devine pas par un compteur.
              and (x.author = me or s.author = me or x.author in (select cinevo.friends_of(me)))
              and s.created_at > now() - interval '60 days'
            group by x.post, x.kind) r group by r.post) t), '{}'),
      -- Mêmes personnes que pour les réactions, plus l'auteur de l'avis. Les 30 dernières réponses de chaque avis.
      'comments', coalesce((select jsonb_object_agg(post, list) from (
          select c.post, jsonb_agg(jsonb_build_object('id', c.id, 'text', c.body, 'date', extract(epoch from c.created_at)::bigint, 'mine', c.author = me,
                 'can_delete', c.author = me or c.owner = me, 'author', jsonb_build_object('id', p.id, 'handle', p.handle, 'name', p.name)) order by c.created_at) list
          from (select x.*, s.author owner, row_number() over (partition by x.post order by x.created_at desc) k
                from cinevo.comments x join cinevo.posts s on s.id = x.post
                where (s.author = me or s.author in (select cinevo.friends_of(me)))
                  and (x.author = me or x.author = s.author or x.author in (select cinevo.friends_of(me)))
                  and s.created_at > now() - interval '60 days') c join cinevo.profiles p on p.id = c.author
          where c.k <= 30 and not p.suspended group by c.post) t), '{}'),
      -- Ce que mes amis ont fait de mes avis depuis deux semaines.
      'news', coalesce((select jsonb_agg(row_ order by d desc) from (
          select e.d, jsonb_build_object('name', p.name, 'title', s.title, 'post', s.id, 'kind', e.kind, 'text', e.body, 'date', extract(epoch from e.d)::bigint) row_
          from (select post, author, kind, '' body, created_at d from cinevo.reactions
                union all select post, author, 'comment', left(body, 80), created_at from cinevo.comments) e
          join cinevo.posts s on s.id = e.post join cinevo.profiles p on p.id = e.author
          where s.author = me and e.author in (select cinevo.friends_of(me)) and e.d > now() - interval '14 days' order by e.d desc limit 30) t), '[]'),
      'inbox', coalesce((select jsonb_agg(row_ order by d desc) from (
          select g.created_at d, jsonb_build_object('id', g.id, 'title', g.title, 'video', g.video, 'note', g.note,
                 'date', extract(epoch from g.created_at)::bigint, 'author', cinevo.card(p)) row_
          from cinevo.suggestions g join cinevo.profiles p on p.id = g.sender
          where g.recipient = me and g.sender in (select cinevo.friends_of(me)) order by g.created_at desc limit 30) t), '[]'),
      -- Un sondage dure une semaine. Les votes sont anonymes : seul le total sort d'ici, jamais qui a voté quoi.
      'polls', coalesce((select jsonb_agg(row_ order by d desc) from (
          select q.created_at d, jsonb_build_object('id', q.id, 'question', q.question, 'options', to_jsonb(q.options), 'mine', q.author = me,
                 'date', extract(epoch from q.created_at)::bigint, 'author', cinevo.card(p),
                 'choice', (select v.choice from cinevo.votes v where v.poll = q.id and v.author = me),
                 'counts', (select jsonb_agg((select count(*) from cinevo.votes v where v.poll = q.id and v.choice = k) order by k) from generate_series(0, cardinality(q.options) - 1) k)) row_
          from cinevo.polls q join cinevo.profiles p on p.id = q.author
          where (q.author = me or q.author in (select cinevo.friends_of(me))) and q.created_at > now() - interval '7 days'
          order by q.created_at desc limit 10) t), '[]'),
      -- Note moyenne du cercle, quand deux personnes au moins ont noté le même titre.
      'ratings', coalesce((select jsonb_object_agg(k, jsonb_build_object('average', a, 'count', n)) from (
          select lower(s.title) k, round(avg(s.stars), 1) a, count(*) n from cinevo.posts s
          where s.kind = 'review' and s.stars > 0 and (s.author = me or s.author in (select cinevo.friends_of(me)))
          group by lower(s.title) having count(distinct s.author) > 1 order by max(s.created_at) desc limit 200) t), '{}'),
      -- Une humeur s'efface d'elle-même au bout d'un jour.
      'moods', coalesce((select jsonb_object_agg(m.author, jsonb_build_object('emoji', m.emoji, 'text', m.body, 'date', extract(epoch from m.created_at)::bigint))
          from cinevo.moods m where m.created_at > now() - interval '24 hours' and (m.author = me or m.author in (select cinevo.friends_of(me)))), '{}'),
      -- Le classement ne compte que les personnes qui montrent leurs tops, et seulement si l'on montre les siens.
      'ranking', case when not mine.share_top then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'seconds', s, 'mine', id = me) order by s desc, name) from (
          select p.id, p.name, coalesce(sum(l.seconds), 0) s from cinevo.profiles p left join cinevo.listens l on l.author = p.id and l.day > current_date - 7
          where p.share_top and (p.id = me or p.id in (select cinevo.friends_of(me))) group by p.id, p.name order by 3 desc limit 20) t), '[]') end);

  elsif op = 'react' then
    if not exists (select 1 from cinevo.posts s where s.id = target and (s.author = me or s.author in (select cinevo.friends_of(me)))) then
      return jsonb_build_object('error', 'introuvable');
    end if;
    if coalesce(args ->> 'kind', '') = '' then
      delete from cinevo.reactions where post = target and author = me;
    else
      begin
        insert into cinevo.reactions (post, author, kind) values (target, me, args ->> 'kind')
        on conflict (post, author) do update set kind = excluded.kind, created_at = now();
      exception when check_violation then return jsonb_build_object('error', 'operation');
      end;
    end if;
    return jsonb_build_object('ok', true);

  elsif op = 'comment' then
    if not exists (select 1 from cinevo.posts s where s.id = target and (s.author = me or s.author in (select cinevo.friends_of(me)))) then
      return jsonb_build_object('error', 'introuvable');
    end if;
    if (select count(*) from cinevo.comments where author = me and created_at > now() - interval '1 day') >= 100 then return jsonb_build_object('error', 'trop'); end if;
    begin
      insert into cinevo.comments (post, author, body) values (target, me, left(trim(coalesce(args ->> 'text', '')), 300));
    exception when check_violation then return jsonb_build_object('error', 'operation');
    end;
    return jsonb_build_object('ok', true);

  elsif op = 'uncomment' then
    -- Chacun efface ses réponses ; l'auteur d'un avis efface aussi celles reçues dessus.
    delete from cinevo.comments c where c.id = target and (c.author = me or exists (select 1 from cinevo.posts s where s.id = c.post and s.author = me));
    return jsonb_build_object('ok', true);

  elsif op = 'poll' then
    if (select count(*) from cinevo.polls where author = me and created_at > now() - interval '1 day') >= 10 then return jsonb_build_object('error', 'trop'); end if;
    if jsonb_typeof(args -> 'options') is distinct from 'array' then return jsonb_build_object('error', 'operation'); end if;
    begin
      insert into cinevo.polls (author, question, options)
      select me, left(trim(coalesce(args ->> 'question', '')), 120), array_agg(o order by i)
      from (select i, left(trim(o), 80) o from jsonb_array_elements_text(args -> 'options') with ordinality x(o, i) where trim(o) <> '' and i <= 8) clean;
    exception when check_violation or not_null_violation then return jsonb_build_object('error', 'operation');
    end;
    delete from cinevo.polls where author = me and created_at < now() - interval '30 days';
    return jsonb_build_object('ok', true);

  elsif op = 'vote' then
    if coalesce(args ->> 'choice', '') !~ '^[0-3]$' or not exists (select 1 from cinevo.polls q where q.id = target and q.created_at > now() - interval '7 days'
         and (args ->> 'choice')::int < cardinality(q.options) and (q.author = me or q.author in (select cinevo.friends_of(me)))) then
      return jsonb_build_object('error', 'introuvable');
    end if;
    insert into cinevo.votes (poll, author, choice) values (target, me, (args ->> 'choice')::smallint)
    on conflict (poll, author) do update set choice = excluded.choice, created_at = now();
    return jsonb_build_object('ok', true);

  elsif op = 'unpoll' then
    delete from cinevo.polls where id = target and author = me;
    return jsonb_build_object('ok', true);

  elsif op = 'suggest' then
    if other is null or other not in (select cinevo.friends_of(me)) then return jsonb_build_object('error', 'introuvable'); end if;
    if (select count(*) from cinevo.suggestions where sender = me and created_at > now() - interval '1 day') >= 30 then return jsonb_build_object('error', 'trop'); end if;
    begin
      insert into cinevo.suggestions (sender, recipient, title, video, note)
      values (me, other, left(trim(args ->> 'title'), 160), coalesce((args ->> 'video')::boolean, false), left(trim(coalesce(args ->> 'note', '')), 140))
      on conflict (sender, recipient, title) do update set note = excluded.note, video = excluded.video, created_at = now();
    exception when check_violation or not_null_violation or data_exception then return jsonb_build_object('error', 'operation');
    end;
    delete from cinevo.suggestions where recipient = other and created_at < now() - interval '90 days';
    return jsonb_build_object('ok', true);

  elsif op = 'dismiss' then
    delete from cinevo.suggestions where id = target and recipient = me;
    return jsonb_build_object('ok', true);

  elsif op = 'mood' then
    if coalesce(trim(args ->> 'emoji'), '') = '' then
      delete from cinevo.moods where author = me;
    else
      begin
        insert into cinevo.moods (author, emoji, body) values (me, trim(args ->> 'emoji'), left(trim(coalesce(args ->> 'text', '')), 60))
        on conflict (author) do update set emoji = excluded.emoji, body = excluded.body, created_at = now();
      exception when check_violation then return jsonb_build_object('error', 'operation');
      end;
    end if;
    return jsonb_build_object('ok', true);
  end if;
  return jsonb_build_object('error', 'operation');
end $$;
revoke all on all functions in schema cinevo from public, anon, authenticated;
grant execute on function cinevo.call(text, jsonb), cinevo.tops(text, jsonb), cinevo.echanges(text, jsonb) to authenticated;

create or replace function public.cinevo(op text, args jsonb default '{}'::jsonb) returns jsonb
language sql security invoker set search_path = '' as $$
  select case when op in ('share_top', 'plays', 'circle', 'friend') then cinevo.tops(op, args)
              when op in ('social', 'react', 'suggest', 'dismiss', 'mood', 'comment', 'uncomment', 'poll', 'vote', 'unpoll') then cinevo.echanges(op, args)
              else cinevo.call(op, args) end
$$;
revoke all on function public.cinevo(text, jsonb) from public, anon;
grant execute on function public.cinevo(text, jsonb) to authenticated;
