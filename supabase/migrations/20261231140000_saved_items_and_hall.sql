-- Saved items: a private list. Only the person who saved an item can see it.
create table public.saved_items (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  listing_id bigint not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);
create index saved_items_listing_id_idx on public.saved_items (listing_id);
alter table public.saved_items enable row level security;
revoke all on public.saved_items from anon, authenticated;
grant select, insert, delete on public.saved_items to authenticated;
create policy "see own saved items" on public.saved_items for select to authenticated using (user_id = (select auth.uid()));
create policy "save an item" on public.saved_items for insert to authenticated with check (user_id = (select auth.uid()));
create policy "unsave an item" on public.saved_items for delete to authenticated using (user_id = (select auth.uid()));

-- Where a buyer can find the item: a hall or area on campus. Optional and public.
alter table public.listings add column hall text check (length(hall) between 1 and 60);
