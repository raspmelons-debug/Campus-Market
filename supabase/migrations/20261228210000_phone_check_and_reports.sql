-- Phone check, free through WhatsApp: the site shows a one-time code, the person sends it to
-- Campus Market on WhatsApp, and WhatsApp tells us which number it came from.
-- check_number = our WhatsApp number (null: the feature is hidden).
-- required     = people must confirm a number before posting or reviewing.
create table public.site_settings (
  id boolean primary key default true check (id),
  check_number text check (check_number ~ '^[0-9]{9,15}$'),
  required boolean not null default false,
  check (not required or check_number is not null)
);
insert into public.site_settings default values;
alter table public.site_settings enable row level security;
revoke all on public.site_settings from anon, authenticated;
grant select on public.site_settings to anon, authenticated;
create policy "read settings" on public.site_settings for select using (true);

create schema private;
create table private.phone_checks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  code text not null unique,
  created_at timestamptz not null default now(),
  problem text
);
create table private.confirmed_phones (
  user_id uuid primary key references auth.users(id) on delete cascade,
  phone text not null unique,
  confirmed_at timestamptz not null default now()
);
alter table private.phone_checks enable row level security;
alter table private.confirmed_phones enable row level security;

alter table public.profiles add column phone_verified boolean not null default false;

-- phone_verified is always worked out here, so nobody can set it for themselves.
create function private.check_phone() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.phone_verified := exists (
    select 1 from private.confirmed_phones c where c.user_id = new.id and c.phone = new.whatsapp);
  if new.whatsapp <> '' and not new.phone_verified
     and (tg_op = 'INSERT' or new.whatsapp is distinct from old.whatsapp)
     and (select required from public.site_settings) then
    raise exception 'Confirm this number on WhatsApp first.';
  end if;
  return new;
end $$;
revoke all on function private.check_phone() from public;
create trigger profiles_check_phone before insert or update on public.profiles
  for each row execute function private.check_phone();

-- Gives the signed-in person a fresh code. It works for 15 minutes.
create function public.start_phone_check() returns text
language plpgsql security definer set search_path = '' as $$
declare new_code text := upper(substr(md5(gen_random_uuid()::text), 1, 8));
begin
  if auth.uid() is null then raise exception 'Log in first.'; end if;
  insert into private.phone_checks (user_id, code) values (auth.uid(), new_code)
    on conflict (user_id) do update set code = excluded.code, created_at = now(), problem = null;
  return new_code;
end $$;

-- What went wrong with the signed-in person's latest check, if anything: 'taken' or 'hidden'.
create function public.phone_check_problem() returns text
language sql stable security definer set search_path = '' as $$
  select problem from private.phone_checks where user_id = auth.uid()
$$;

-- Called only by the whatsapp-check function, with the number WhatsApp gave us.
create function public.finish_phone_check(p_code text, p_phone text) returns text
language plpgsql security definer set search_path = '' as $$
declare who uuid;
begin
  select user_id into who from private.phone_checks
    where code = p_code and created_at > now() - interval '15 minutes' for update;
  if who is null then return 'unknown'; end if;
  if coalesce(p_phone, '') = '' then
    update private.phone_checks set problem = 'hidden' where user_id = who;
    return 'hidden';
  end if;
  if exists (select 1 from private.confirmed_phones where phone = p_phone and user_id <> who) then
    update private.phone_checks set problem = 'taken' where user_id = who;
    return 'taken';
  end if;
  insert into private.confirmed_phones (user_id, phone) values (who, p_phone)
    on conflict (user_id) do update set phone = excluded.phone, confirmed_at = now();
  update public.profiles set whatsapp = p_phone where id = who;
  delete from private.phone_checks where user_id = who;
  return 'ok';
end $$;
revoke all on function public.start_phone_check(), public.phone_check_problem(), public.finish_phone_check(text, text) from public, anon, authenticated;
grant execute on function public.start_phone_check(), public.phone_check_problem() to authenticated;
grant execute on function public.finish_phone_check(text, text) to service_role;

-- Browsing and logging in never need a confirmed number.
create policy "confirmed number to post" on public.listings as restrictive for insert to authenticated
  with check (not (select required from public.site_settings)
    or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.phone_verified));
create policy "confirmed number to review" on public.reviews as restrictive for insert to authenticated
  with check (not (select required from public.site_settings)
    or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.phone_verified));

-- Reports. They now survive the listing or review being deleted, and keep a note of what it said.
alter table public.reports
  add column details text check (length(details) <= 1000),
  add column about text,
  add column reported_user uuid,
  add column handled boolean not null default false,
  add constraint reports_reason_length check (length(reason) between 1 and 1000),
  drop constraint reports_listing_id_fkey,
  drop constraint reports_review_id_fkey,
  add constraint reports_listing_id_fkey foreign key (listing_id) references public.listings(id) on delete set null,
  add constraint reports_review_id_fkey foreign key (review_id) references public.reviews(id) on delete set null;
create unique index reports_once_per_listing on public.reports (reporter_id, listing_id);
create unique index reports_once_per_review on public.reports (reporter_id, review_id);
create index reports_listing_id_idx on public.reports (listing_id);
create index reports_review_id_idx on public.reports (review_id);

create function private.fill_report() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.listing_id is not null then
    select l.title, l.seller_id into new.about, new.reported_user from public.listings l where l.id = new.listing_id;
    new.review_id := null;
  else
    select coalesce(r.comment, ''), r.reviewer_id into new.about, new.reported_user from public.reviews r where r.id = new.review_id;
  end if;
  if new.reported_user is null then raise exception 'That listing or review is no longer there.'; end if;
  new.handled := false;
  new.created_at := now();
  return new;
end $$;
revoke all on function private.fill_report() from public;
create trigger reports_fill before insert on public.reports
  for each row execute function private.fill_report();
