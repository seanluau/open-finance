-- Open Finance — initial schema
-- Money is stored as integer centavos (PHP minor units) to avoid floating-point
-- precision issues. All user-owned rows are protected by RLS.

-- Keep updated_at current on row updates.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_display_name_len
    check (display_name is null or char_length(trim(display_name)) between 1 and 80)
);

create table public.categories (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  type text not null check (type in ('income', 'expense')),
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint categories_name_len
    check (char_length(trim(name)) between 1 and 60),
  constraint categories_id_user_type_key unique (id, user_id, type)
);

create unique index categories_user_type_name_key
  on public.categories (user_id, type, lower(trim(name)));
create index categories_user_id_idx on public.categories (user_id);

create table public.transactions (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  category_id bigint not null,
  type text not null check (type in ('income', 'expense')),
  amount_centavos bigint not null check (amount_centavos > 0),
  description text not null default '',
  occurred_on date not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint transactions_description_len
    check (char_length(description) <= 200),
  constraint transactions_category_fkey
    foreign key (category_id, user_id, type)
    references public.categories (id, user_id, type)
    on delete restrict
);

create index transactions_user_date_idx
  on public.transactions (user_id, occurred_on desc);
create index transactions_user_category_idx
  on public.transactions (user_id, category_id);
create index transactions_category_id_idx on public.transactions (category_id);

create table public.budgets (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  category_id bigint not null,
  category_type text not null default 'expense' check (category_type = 'expense'),
  month date not null,
  limit_centavos bigint not null check (limit_centavos > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint budgets_month_first_day
    check (month = date_trunc('month', month)::date),
  constraint budgets_user_category_month_key
    unique (user_id, category_id, month),
  constraint budgets_category_fkey
    foreign key (category_id, user_id, category_type)
    references public.categories (id, user_id, type)
    on delete cascade
);

create index budgets_user_month_idx on public.budgets (user_id, month);
create index budgets_category_id_idx on public.budgets (category_id);

-- Profiles and default categories are created for every new auth user.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name'),
    new.raw_user_meta_data ->> 'avatar_url'
  )
  on conflict (id) do nothing;

  insert into public.categories (user_id, name, type, is_default)
  values
    (new.id, 'Salary', 'income', true),
    (new.id, 'Freelance', 'income', true),
    (new.id, 'Business', 'income', true),
    (new.id, 'Investments', 'income', true),
    (new.id, 'Gifts', 'income', true),
    (new.id, 'Other Income', 'income', true),
    (new.id, 'Food & Dining', 'expense', true),
    (new.id, 'Groceries', 'expense', true),
    (new.id, 'Transportation', 'expense', true),
    (new.id, 'Housing & Rent', 'expense', true),
    (new.id, 'Utilities', 'expense', true),
    (new.id, 'Bills & Subscriptions', 'expense', true),
    (new.id, 'Health', 'expense', true),
    (new.id, 'Shopping', 'expense', true),
    (new.id, 'Entertainment', 'expense', true),
    (new.id, 'Education', 'expense', true),
    (new.id, 'Travel', 'expense', true),
    (new.id, 'Insurance', 'expense', true),
    (new.id, 'Savings', 'expense', true),
    (new.id, 'Personal Care', 'expense', true),
    (new.id, 'Gifts & Donations', 'expense', true),
    (new.id, 'Other Expenses', 'expense', true)
  on conflict do nothing;

  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

create trigger categories_set_updated_at
  before update on public.categories
  for each row execute function public.set_updated_at();

create trigger transactions_set_updated_at
  before update on public.transactions
  for each row execute function public.set_updated_at();

create trigger budgets_set_updated_at
  before update on public.budgets
  for each row execute function public.set_updated_at();

-- Backfill existing auth users.
insert into public.profiles (id, display_name, avatar_url)
select
  u.id,
  coalesce(u.raw_user_meta_data ->> 'full_name', u.raw_user_meta_data ->> 'name'),
  u.raw_user_meta_data ->> 'avatar_url'
from auth.users u
on conflict (id) do nothing;

insert into public.categories (user_id, name, type, is_default)
select u.id, c.name, c.type, true
from auth.users u
cross join (
  values
    ('Salary', 'income'),
    ('Freelance', 'income'),
    ('Business', 'income'),
    ('Investments', 'income'),
    ('Gifts', 'income'),
    ('Other Income', 'income'),
    ('Food & Dining', 'expense'),
    ('Groceries', 'expense'),
    ('Transportation', 'expense'),
    ('Housing & Rent', 'expense'),
    ('Utilities', 'expense'),
    ('Bills & Subscriptions', 'expense'),
    ('Health', 'expense'),
    ('Shopping', 'expense'),
    ('Entertainment', 'expense'),
    ('Education', 'expense'),
    ('Travel', 'expense'),
    ('Insurance', 'expense'),
    ('Savings', 'expense'),
    ('Personal Care', 'expense'),
    ('Gifts & Donations', 'expense'),
    ('Other Expenses', 'expense')
) as c(name, type)
on conflict do nothing;

-- Row Level Security.
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.transactions enable row level security;
alter table public.budgets enable row level security;

create policy profiles_select_own on public.profiles
  for select to authenticated
  using ((select auth.uid()) = id);

create policy profiles_insert_own on public.profiles
  for insert to authenticated
  with check ((select auth.uid()) = id);

create policy profiles_update_own on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create policy categories_select_own on public.categories
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy categories_insert_own on public.categories
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

create policy categories_update_own on public.categories
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create policy categories_delete_own on public.categories
  for delete to authenticated
  using ((select auth.uid()) = user_id);

create policy transactions_select_own on public.transactions
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy transactions_insert_own on public.transactions
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

create policy transactions_update_own on public.transactions
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create policy transactions_delete_own on public.transactions
  for delete to authenticated
  using ((select auth.uid()) = user_id);

create policy budgets_select_own on public.budgets
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy budgets_insert_own on public.budgets
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

create policy budgets_update_own on public.budgets
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create policy budgets_delete_own on public.budgets
  for delete to authenticated
  using ((select auth.uid()) = user_id);

-- Table privileges (anon gets nothing; authenticated access is still filtered by RLS).
revoke all on public.profiles, public.categories, public.transactions, public.budgets
  from anon, public;
grant select, insert, update, delete
  on public.profiles, public.categories, public.transactions, public.budgets
  to authenticated;
grant usage, select
  on sequence public.categories_id_seq, public.transactions_id_seq, public.budgets_id_seq
  to authenticated;

-- Trigger functions are not callable as RPCs.
revoke all on function public.handle_new_user() from public, anon, authenticated;
revoke all on function public.set_updated_at() from public, anon, authenticated;
