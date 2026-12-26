-- Cinevo Pro : ce que chacun écoute et regarde le plus, montré à ses amis seulement s'il l'a demandé.
alter table cinevo.profiles add column share_top boolean not null default false;

-- Totaux par jour et par appareil : chaque envoi remplace ceux de l'appareil, donc un titre
-- oublié dans l'historique disparaît aussi d'ici.
create table cinevo.listens (
  author uuid not null references cinevo.profiles(id) on delete cascade,
  device text not null check (device ~ '^[A-Za-z0-9-]{8,40}$'),
  day date not null,
  video boolean not null,
  title text not null check (char_length(title) between 1 and 160),
  seconds integer not null check (seconds between 1 and 86400),
  plays integer not null check (plays between 1 and 1000),
  primary key (author, device, day, video, title)
);
create index listens_author_day on cinevo.listens (author, day);
alter table cinevo.listens enable row level security;
revoke all on cinevo.listens from public, anon, authenticated;

-- Artiste ou début du titre, pour comparer deux goûts : « Himra - Number One » et « Himra - Yorobo ».
create function cinevo.taste(title text) returns text language sql immutable set search_path = '' as $$
  select lower(trim(split_part(title, ' - ', 1)))
$$;

create function cinevo.tops(op text, args jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  mine cinevo.profiles;
  who cinevo.profiles;
  since timestamptz;
  code text;
  shared int;
  a int;
  b int;
begin
  if me is null or coalesce((select auth.jwt() ->> 'is_anonymous')::boolean, false) then
    return jsonb_build_object('error', 'connexion');
  end if;
  args := coalesce(args, '{}'::jsonb);
  select * into mine from cinevo.profiles where id = me;
  if mine.id is null then return jsonb_build_object('error', 'profil'); end if;
  if mine.suspended then return jsonb_build_object('error', 'suspendu'); end if;

  if op = 'share_top' then
    update cinevo.profiles set share_top = coalesce((args ->> 'on')::boolean, false) where id = me returning * into mine;
    if not mine.share_top then delete from cinevo.listens where author = me; end if;
    return jsonb_build_object('share', mine.share_top);

  elsif op = 'plays' then
    if not mine.share_top then return jsonb_build_object('error', 'activite_privee'); end if;
    code := args ->> 'device';
    if code is null or code !~ '^[A-Za-z0-9-]{8,40}$' or jsonb_typeof(args -> 'items') is distinct from 'array'
       or jsonb_array_length(args -> 'items') > 400 then return jsonb_build_object('error', 'operation'); end if;
    if (select count(distinct device) from cinevo.listens where author = me and device <> code) >= 8 then return jsonb_build_object('error', 'trop'); end if;
    begin
      -- Dans le même bloc : si l'envoi est mal formé, les anciens totaux restent.
      delete from cinevo.listens where author = me and (device = code or day < current_date - 60);
      insert into cinevo.listens (author, device, day, video, title, seconds, plays)
      select me, code, (i ->> 'day')::date, coalesce((i ->> 'video')::boolean, false), left(trim(i ->> 'title'), 160),
             least(86400, greatest(1, sum((i ->> 'seconds')::numeric)))::int, least(1000, greatest(1, sum((i ->> 'plays')::numeric)))::int
      from jsonb_array_elements(args -> 'items') i
      where coalesce(trim(i ->> 'title'), '') <> '' and (i ->> 'day')::date between current_date - 31 and current_date + 1
      group by 3, 4, 5;
    exception when data_exception or check_violation or not_null_violation then return jsonb_build_object('error', 'operation');
    end;
    return jsonb_build_object('ok', true);

  elsif op = 'circle' then
    return (
      with circle as (
        select p.id, p.name from cinevo.profiles p
        where p.share_top and not p.suspended and (p.id = me or exists (select 1 from cinevo.friendships f
          where f.accepted and me in (f.requester, f.addressee) and p.id in (f.requester, f.addressee)))),
      week as (
        select l.author, c.name, l.title, l.video, sum(l.seconds) s, sum(l.plays) n from cinevo.listens l join circle c on c.id = l.author
        where l.day > current_date - 7 group by 1, 2, 3, 4),
      best as (
        select min(title) title, video, sum(s) s, sum(n) n, count(distinct author) people, jsonb_agg(name order by s desc) names
        from week group by lower(title), video order by count(distinct author) desc, sum(s) desc limit 10)
      select jsonb_build_object('share', mine.share_top,
        'top', coalesce((select jsonb_agg(jsonb_build_object('title', title, 'video', video, 'seconds', s, 'plays', n, 'names', names)
                                          order by people desc, s desc) from best), '[]'),
        'friends', coalesce((select jsonb_object_agg(author, jsonb_build_object('seconds', total, 'title', title, 'video', video)) from (
            select distinct on (author) author, title, video, sum(s) over (partition by author) total from week where author <> me order by author, s desc) x), '{}')));

  elsif op = 'friend' then
    if coalesce(args ->> 'id', '') !~ '^[0-9a-f-]{36}$' then return jsonb_build_object('error', 'introuvable'); end if;
    select * into who from cinevo.profiles where id = (args ->> 'id')::uuid and not suspended;
    if who.id is null then return jsonb_build_object('error', 'introuvable'); end if;
    if who.id <> me then
      select f.created_at into since from cinevo.friendships f where f.accepted and me in (f.requester, f.addressee) and who.id in (f.requester, f.addressee);
      if since is null then return jsonb_build_object('error', 'introuvable'); end if;
    end if;
    if who.share_top and who.id <> me then
      select count(*) into a from (select distinct cinevo.taste(title) from cinevo.listens where author = me and day > current_date - 30) x;
      select count(*) into b from (select distinct cinevo.taste(title) from cinevo.listens where author = who.id and day > current_date - 30) x;
      select count(*) into shared from (select cinevo.taste(title) from cinevo.listens where author = me and day > current_date - 30
        intersect select cinevo.taste(title) from cinevo.listens where author = who.id and day > current_date - 30) x;
    end if;
    return cinevo.card(who) || jsonb_build_object('mine', who.id = me, 'share', who.share_top, 'since', extract(epoch from since)::bigint) ||
      case when not who.share_top then '{}'::jsonb else (
        with l as (select * from cinevo.listens where author = who.id and day > current_date - 30),
        t as (select min(title) title, video, sum(seconds) s, sum(plays) n, row_number() over (partition by video order by sum(seconds) desc, min(title)) r
              from l group by lower(title), video)
        select jsonb_build_object(
          'audio', coalesce((select sum(seconds) from l where not video), 0),
          'video_seconds', coalesce((select sum(seconds) from l where video), 0),
          'days', (select jsonb_agg(coalesce((select sum(seconds) from l where l.day = d::date), 0) order by d) from generate_series(current_date - 6, current_date, interval '1 day') d),
          'songs', coalesce((select jsonb_agg(jsonb_build_object('title', title, 'seconds', s, 'plays', n) order by r) from t where not video and r <= 5), '[]'),
          'videos', coalesce((select jsonb_agg(jsonb_build_object('title', title, 'seconds', s, 'plays', n) order by r) from t where video and r <= 5), '[]'),
          'match', case when least(a, b) >= 3 then round(100.0 * shared / least(a, b)) end,
          'common', coalesce((select jsonb_agg(title order by s desc) from (
              select t.title, t.s from t where who.id <> me and exists (select 1 from cinevo.listens m
                where m.author = me and m.day > current_date - 30 and lower(m.title) = lower(t.title) and m.video = t.video) order by t.s desc limit 5) c), '[]'))) end;
  end if;
  return jsonb_build_object('error', 'operation');
end $$;
revoke all on all functions in schema cinevo from public, anon, authenticated;
grant execute on function cinevo.call(text, jsonb), cinevo.tops(text, jsonb) to authenticated;

create or replace function public.cinevo(op text, args jsonb default '{}'::jsonb) returns jsonb
language sql security invoker set search_path = '' as $$
  select case when op in ('share_top', 'plays', 'circle', 'friend') then cinevo.tops(op, args) else cinevo.call(op, args) end
$$;
revoke all on function public.cinevo(text, jsonb) from public, anon;
grant execute on function public.cinevo(text, jsonb) to authenticated;
