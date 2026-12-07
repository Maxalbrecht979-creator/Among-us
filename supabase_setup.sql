-- Starship Sabotage 3D Online – Supabase Setup
-- Supabase Dashboard -> SQL Editor -> New query -> alles einfügen -> Run

-- 1) Profile (Benutzername), wird automatisch bei der Registrierung angelegt
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null check (username ~ '^[A-Za-z0-9_]{3,16}$'),
  created_at timestamptz not null default now()
);
create unique index profiles_username_key on public.profiles (lower(username));

create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username)
  values (new.id, new.raw_user_meta_data->>'username');
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 2) Freundschaften
create table public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  addressee uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted')),
  created_at timestamptz not null default now(),
  check (requester <> addressee)
);
create unique index friendships_pair
  on public.friendships (least(requester, addressee), greatest(requester, addressee));

-- 3) Lobbys + Einladungen
create table public.lobbies (
  id uuid primary key default gen_random_uuid(),
  host uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  map text not null default 'a',
  status text not null default 'waiting' check (status in ('waiting','playing')),
  created_at timestamptz not null default now()
);

create table public.lobby_invites (
  id uuid primary key default gen_random_uuid(),
  lobby_id uuid not null references public.lobbies(id) on delete cascade,
  from_user uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  to_user uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (lobby_id, to_user)
);

-- 4) Rechte + Row Level Security
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.friendships, public.lobbies, public.lobby_invites to authenticated;

alter table public.profiles      enable row level security;
alter table public.friendships   enable row level security;
alter table public.lobbies       enable row level security;
alter table public.lobby_invites enable row level security;

create policy "profiles_read" on public.profiles
  for select to authenticated using (true);

create policy "fs_select" on public.friendships
  for select to authenticated using (auth.uid() in (requester, addressee));
create policy "fs_insert" on public.friendships
  for insert to authenticated with check (requester = auth.uid() and status = 'pending');
create policy "fs_update" on public.friendships
  for update to authenticated using (addressee = auth.uid())
  with check (addressee = auth.uid() and status = 'accepted');
create policy "fs_delete" on public.friendships
  for delete to authenticated using (auth.uid() in (requester, addressee));

create policy "lobbies_read" on public.lobbies
  for select to authenticated using (true);
create policy "lobbies_insert" on public.lobbies
  for insert to authenticated with check (host = auth.uid());
create policy "lobbies_update" on public.lobbies
  for update to authenticated using (host = auth.uid());
create policy "lobbies_delete" on public.lobbies
  for delete to authenticated using (host = auth.uid());

create policy "inv_select" on public.lobby_invites
  for select to authenticated using (auth.uid() in (from_user, to_user));
create policy "inv_insert" on public.lobby_invites
  for insert to authenticated with check (
    from_user = auth.uid()
    and exists (
      select 1 from public.friendships f
      where f.status = 'accepted'
        and ((f.requester = auth.uid() and f.addressee = to_user)
          or (f.addressee = auth.uid() and f.requester = to_user))
    )
  );
create policy "inv_delete" on public.lobby_invites
  for delete to authenticated using (auth.uid() in (from_user, to_user));

-- 5) Realtime für Anfragen und Einladungen
alter publication supabase_realtime add table public.friendships, public.lobby_invites;
