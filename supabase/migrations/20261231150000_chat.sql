-- In-app chat. A message is private to the two people in it, and can't be edited afterwards.
create table public.messages (
  id bigint generated always as identity primary key,
  sender_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  listing_id bigint references public.listings(id) on delete set null,
  about text,
  body text not null check (length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  check (sender_id <> recipient_id)
);
create index messages_sender_idx on public.messages (sender_id, created_at);
create index messages_recipient_idx on public.messages (recipient_id, sender_id);
create index messages_listing_idx on public.messages (listing_id);

create table public.blocks (
  blocker_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index blocks_blocked_idx on public.blocks (blocked_id);

alter table public.messages enable row level security;
alter table public.blocks enable row level security;
revoke all on public.messages, public.blocks from anon, authenticated;
grant select on public.messages, public.blocks to authenticated;
grant insert (recipient_id, listing_id, body), update (read_at) on public.messages to authenticated;
grant insert (blocked_id), delete on public.blocks to authenticated;

create policy "see own messages" on public.messages for select to authenticated
  using ((select auth.uid()) in (sender_id, recipient_id));
create policy "send as yourself" on public.messages for insert to authenticated
  with check (sender_id = (select auth.uid()));
create policy "mark received as read" on public.messages for update to authenticated
  using (recipient_id = (select auth.uid())) with check (recipient_id = (select auth.uid()));
create policy "confirmed number to message" on public.messages as restrictive for insert to authenticated
  with check (not (select required from public.site_settings)
    or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.phone_verified));
create policy "see own blocks" on public.blocks for select to authenticated using (blocker_id = (select auth.uid()));
create policy "block someone" on public.blocks for insert to authenticated with check (blocker_id = (select auth.uid()));
create policy "unblock someone" on public.blocks for delete to authenticated using (blocker_id = (select auth.uid()));

-- A chat starts from one of the other person's listings. After that both can write.
create function private.check_message() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.blocks b where (b.blocker_id, b.blocked_id) in
      ((new.sender_id, new.recipient_id), (new.recipient_id, new.sender_id))) then
    raise exception 'You can''t message this person.';
  end if;
  if (select count(*) from public.messages m
      where m.sender_id = new.sender_id and m.created_at > now() - interval '1 minute') >= 20 then
    raise exception 'You are sending messages too fast. Wait a minute.';
  end if;
  if new.listing_id is not null then
    select l.title into new.about from public.listings l
      where l.id = new.listing_id and l.seller_id = new.recipient_id;
    if not found then raise exception 'That listing is no longer there.'; end if;
  elsif not exists (select 1 from public.messages m
      where (m.sender_id, m.recipient_id) in ((new.sender_id, new.recipient_id), (new.recipient_id, new.sender_id))) then
    raise exception 'Start the chat from a listing.';
  end if;
  return new;
end $$;
revoke all on function private.check_message() from public;
create trigger messages_check before insert on public.messages
  for each row execute function private.check_message();

-- Messages can be reported, like listings and reviews, and the report keeps what was written.
alter table public.reports add column message_id bigint references public.messages(id) on delete set null;
create unique index reports_once_per_message on public.reports (reporter_id, message_id);
create index reports_message_id_idx on public.reports (message_id);
create or replace function private.fill_report() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.reported_user := null;
  if new.listing_id is not null then
    select l.title, l.seller_id into new.about, new.reported_user from public.listings l where l.id = new.listing_id;
    new.review_id := null;
    new.message_id := null;
  elsif new.review_id is not null then
    select coalesce(r.comment, ''), r.reviewer_id into new.about, new.reported_user from public.reviews r where r.id = new.review_id;
    new.message_id := null;
  else
    select m.body, m.sender_id into new.about, new.reported_user from public.messages m
      where m.id = new.message_id and m.recipient_id = new.reporter_id;
  end if;
  if new.reported_user is null then raise exception 'That listing, review or message is no longer there.'; end if;
  new.handled := false;
  new.created_at := now();
  return new;
end $$;
