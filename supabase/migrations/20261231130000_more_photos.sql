-- photo_url stays the cover; the other photos of a listing go here, in the order they are shown.
alter table public.listings
  add column more_photos text[] not null default '{}'
  constraint listings_more_photos_limit check (cardinality(more_photos) <= 5);
