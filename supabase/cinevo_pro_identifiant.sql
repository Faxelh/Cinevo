-- Se connecter avec son nom d'utilisateur. L'e-mail correspondant n'est donné qu'à la fonction serveur « cinevo-connexion »
-- (clé secrète), jamais aux applications : sinon n'importe qui pourrait lire l'e-mail d'un membre.
create table cinevo.attempts (
  id bigint generated always as identity primary key,
  handle text not null,
  origin text not null,            -- empreinte de l'adresse réseau, jamais l'adresse elle-même
  created_at timestamptz not null default now()
);
create index attempts_handle on cinevo.attempts (handle, created_at);
create index attempts_origin on cinevo.attempts (origin, created_at);
alter table cinevo.attempts enable row level security;
revoke all on cinevo.attempts from public, anon, authenticated;

create function cinevo.identify(who text, origin_ text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  word text := lower(trim(both ' @' from coalesce(who, '')));
  address text;
begin
  if word !~ '^[a-z0-9_.]{3,24}$' or coalesce(origin_, '') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('error', 'identifiants'); end if;
  delete from cinevo.attempts where created_at < now() - interval '1 day';
  -- Un quart d'heure : 8 essais par personne et par adresse, 30 par adresse, 30 par nom d'utilisateur.
  if (select count(*) from cinevo.attempts a where a.handle = word and a.origin = origin_ and a.created_at > now() - interval '15 minutes') >= 8
     or (select count(*) from cinevo.attempts a where a.origin = origin_ and a.created_at > now() - interval '15 minutes') >= 30
     or (select count(*) from cinevo.attempts a where a.handle = word and a.created_at > now() - interval '15 minutes') >= 30 then
    return jsonb_build_object('error', 'patience');
  end if;
  insert into cinevo.attempts (handle, origin) values (word, origin_);
  select u.email into address from cinevo.profiles p join auth.users u on u.id = p.id where p.handle = word and not p.suspended;
  return jsonb_build_object('email', address);
end $$;
revoke all on function cinevo.identify(text, text) from public, anon, authenticated;
grant usage on schema cinevo to service_role;
grant execute on function cinevo.identify(text, text) to service_role;

create function public.cinevo_identify(who text, origin_ text) returns jsonb
language sql security invoker set search_path = '' as $$ select cinevo.identify(who, origin_) $$;
revoke all on function public.cinevo_identify(text, text) from public, anon, authenticated;
grant execute on function public.cinevo_identify(text, text) to service_role;
