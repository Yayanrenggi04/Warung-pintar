-- =====================================================================
-- Warung Pintar 2.0 - penyimpanan data di server (Supabase)
--
-- Cara memakai:
--   1. Buka proyek Supabase Anda, lalu menu "SQL Editor".
--   2. Tempel seluruh isi berkas ini, lalu tekan "Run".
--   3. Selesai. Skrip ini aman dijalankan berulang kali.
--
-- Isi: satu tabel (wp_rows) untuk produk, penjualan, biaya, dan profil toko,
-- dengan Row Level Security. Setiap pemilik akun hanya bisa membaca dan
-- mengubah barisnya sendiri. Kunci "anon" tanpa login tidak bisa mengakses apa pun.
-- =====================================================================

create table if not exists public.wp_rows (
  user_id    uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  kind       text        not null check (kind in ('product', 'sale', 'expense', 'profile')),
  id         text        not null check (char_length(id) between 1 and 80),
  data       jsonb       not null default '{}'::jsonb check (octet_length(data::text) <= 100000),
  ts         bigint      not null default 0,        -- waktu terakhir diubah di perangkat (milidetik)
  deleted    boolean     not null default false,    -- true = sudah dihapus, disimpan agar perangkat lain ikut menghapus
  updated_at timestamptz not null default now(),    -- diisi server, dipakai untuk menarik perubahan baru
  primary key (user_id, kind, id)
);

create index if not exists wp_rows_user_updated_idx on public.wp_rows (user_id, updated_at);

-- Setiap baris yang ditulis: (1) waktu server dicatat otomatis, (2) waktu ubah dari
-- perangkat tidak boleh lebih dari semenit di depan jam server, (3) tulisan yang lebih
-- lama dari isi di server diabaikan, sehingga perangkat yang baru online tidak menimpa
-- perubahan yang lebih baru dari perangkat lain.
create or replace function public.wp_rows_touch()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.ts := least(new.ts, (extract(epoch from now()) * 1000)::bigint + 60000);
  if tg_op = 'UPDATE' and new.ts < old.ts then
    return null;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists wp_rows_touch on public.wp_rows;
create trigger wp_rows_touch
  before insert or update on public.wp_rows
  for each row execute function public.wp_rows_touch();

-- Keamanan: hanya pemilik baris yang boleh membaca dan menulis.
alter table public.wp_rows enable row level security;

drop policy if exists "wp_rows_select_own" on public.wp_rows;
create policy "wp_rows_select_own" on public.wp_rows
  for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "wp_rows_insert_own" on public.wp_rows;
create policy "wp_rows_insert_own" on public.wp_rows
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "wp_rows_update_own" on public.wp_rows;
create policy "wp_rows_update_own" on public.wp_rows
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "wp_rows_delete_own" on public.wp_rows;
create policy "wp_rows_delete_own" on public.wp_rows
  for delete to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.wp_rows from anon;
revoke all on public.wp_rows from public;
revoke all on public.wp_rows from authenticated;   -- buang hak bawaan Supabase (mis. truncate), lalu beri yang perlu saja
grant select, insert, update, delete on public.wp_rows to authenticated;

-- ---------------------------------------------------------------------
-- Opsional: tampilan yang mudah dibaca di Table Editor Supabase.
-- Hanya menampilkan data akun yang sedang login (di Table Editor, jalankan
-- sebagai pemilik proyek, jadi lihat tabel wp_rows langsung untuk semua data).
-- ---------------------------------------------------------------------
do $$
begin
  if current_setting('server_version_num')::int >= 150000 then
    execute $v$
      create or replace view public.wp_produk with (security_invoker = true) as
      select id,
             data->>'n'              as nama,
             data->>'b'              as barcode,
             (data->>'c')::numeric   as hpp,
             (data->>'p')::numeric   as harga_jual,
             (data->>'s')::numeric   as stok,
             (data->>'m')::numeric   as stok_minimum,
             to_timestamp(ts / 1000.0) as diubah
      from public.wp_rows
      where kind = 'product' and not deleted
    $v$;
    execute $v$
      create or replace view public.wp_penjualan with (security_invoker = true) as
      select id,
             to_timestamp((data->>'t')::numeric / 1000.0) as waktu,
             (data->>'total')::numeric as total,
             (data->>'disc')::numeric  as diskon,
             jsonb_array_length(data->'items') as jumlah_jenis_barang,
             data->'items'             as barang
      from public.wp_rows
      where kind = 'sale' and not deleted
    $v$;
    execute $v$
      create or replace view public.wp_biaya with (security_invoker = true) as
      select id,
             to_timestamp((data->>'t')::numeric / 1000.0) as waktu,
             data->>'c'              as kategori,
             data->>'n'              as catatan,
             (data->>'a')::numeric   as jumlah
      from public.wp_rows
      where kind = 'expense' and not deleted
    $v$;
    execute 'revoke all on public.wp_produk, public.wp_penjualan, public.wp_biaya from anon, authenticated';
    execute 'grant select on public.wp_produk, public.wp_penjualan, public.wp_biaya to authenticated';
  end if;
end
$$;

-- ---------------------------------------------------------------------
-- Hapus akun sendiri (tombol "Hapus akun" di Pengaturan).
-- Menghapus akun pemilik dan, lewat ON DELETE CASCADE, semua barisnya di wp_rows.
-- ---------------------------------------------------------------------
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  delete from auth.users where id = uid;
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- =====================================================================
-- Premium (Rp 30.000 per bulan, pembayaran manual dikonfirmasi pemilik)
-- =====================================================================
-- Warung Pintar Premium: langganan bulanan, bayar manual lalu dikonfirmasi pemilik.
-- Pelanggan hanya bisa MEMBACA statusnya sendiri. Semua perubahan lewat fungsi di bawah.

create table if not exists public.wp_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.wp_admins enable row level security;

create table if not exists public.wp_subscriptions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  premium_until timestamptz not null,
  updated_at timestamptz not null default now()
);
alter table public.wp_subscriptions enable row level security;

create table if not exists public.wp_payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  email text not null,
  months int not null check (months in (1,3,6,12)),
  amount int not null check (amount >= 0),
  ref text not null unique,
  method text not null default '',
  payer text not null default '',
  note text not null default '',
  source text not null default 'transfer' check (source in ('transfer','manual')),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create index if not exists wp_payments_user_idx on public.wp_payments (user_id, created_at desc);
create index if not exists wp_payments_status_idx on public.wp_payments (status, created_at);
alter table public.wp_payments enable row level security;

create table if not exists public.wp_billing (
  id int primary key check (id = 1),
  price int not null default 30000 check (price > 0),
  info jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
insert into public.wp_billing (id) values (1) on conflict (id) do nothing;
alter table public.wp_billing enable row level security;

revoke all on public.wp_admins, public.wp_subscriptions, public.wp_payments, public.wp_billing from anon, authenticated;
grant select on public.wp_subscriptions, public.wp_payments, public.wp_billing to authenticated;

create policy wp_subscriptions_select_own on public.wp_subscriptions for select to authenticated using (user_id = (select auth.uid()));
create policy wp_payments_select_own on public.wp_payments for select to authenticated using (user_id = (select auth.uid()));
create policy wp_billing_select_all on public.wp_billing for select to authenticated using (true);

create or replace function public.wp_is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.wp_admins a where a.user_id = (select auth.uid()));
$$;

create or replace function public.wp_ms(t timestamptz) returns bigint
language sql immutable set search_path = '' as $$
  select case when t is null then 0 else (extract(epoch from t) * 1000)::bigint end;
$$;

create or replace function public.wp_my_plan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b record; until_ts timestamptz;
begin
  if uid is null then raise exception 'auth_required' using errcode = '42501'; end if;
  select * into b from public.wp_billing where id = 1;
  select s.premium_until into until_ts from public.wp_subscriptions s where s.user_id = uid;
  return jsonb_build_object(
    'now', public.wp_ms(now()),
    'until', public.wp_ms(until_ts),
    'admin', public.wp_is_admin(),
    'price', coalesce(b.price, 30000),
    'info', coalesce(b.info, '{}'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'months', r.months, 'amount', r.amount,
        'method', r.method, 'status', r.status, 'source', r.source, 'created', public.wp_ms(r.created_at)) order by r.created_at desc)
      from (select * from public.wp_payments p where p.user_id = uid order by p.created_at desc limit 8) r), '[]'::jsonb)
  );
end $$;

create or replace function public.wp_request_premium(p_months int, p_method text, p_payer text, p_note text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); em text; price int; r public.wp_payments;
begin
  if uid is null then raise exception 'auth_required' using errcode = '42501'; end if;
  if p_months not in (1,3,6,12) then raise exception 'bad_months' using errcode = '22023'; end if;
  if (select count(*) from public.wp_payments p where p.user_id = uid and p.status = 'pending') >= 3 then
    raise exception 'too_many_pending' using errcode = '22023';
  end if;
  select u.email into em from auth.users u where u.id = uid;
  select b.price into price from public.wp_billing b where b.id = 1;
  insert into public.wp_payments (user_id, email, months, amount, ref, method, payer, note)
  values (uid, coalesce(em, ''), p_months, coalesce(price, 30000) * p_months,
          'WP-' || upper(substr(md5(gen_random_uuid()::text), 1, 6)),
          left(coalesce(p_method, ''), 40), left(coalesce(p_payer, ''), 60), left(coalesce(p_note, ''), 200))
  returning * into r;
  return jsonb_build_object('id', r.id, 'ref', r.ref, 'months', r.months, 'amount', r.amount, 'status', r.status, 'created', public.wp_ms(r.created_at));
end $$;

create or replace function public.wp_cancel_request(p_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); n int;
begin
  if uid is null then raise exception 'auth_required' using errcode = '42501'; end if;
  update public.wp_payments set status = 'cancelled', decided_at = now() where id = p_id and user_id = uid and status = 'pending';
  get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

create or replace function public.wp_admin_overview() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.wp_is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  return jsonb_build_object(
    'now', public.wp_ms(now()),
    'pending', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'email', p.email, 'months', p.months, 'amount', p.amount,
        'ref', p.ref, 'method', p.method, 'payer', p.payer, 'note', p.note, 'created', public.wp_ms(p.created_at)) order by p.created_at)
      from public.wp_payments p where p.status = 'pending'), '[]'::jsonb),
    'active', coalesce((select jsonb_agg(jsonb_build_object('email', u.email, 'until', public.wp_ms(s.premium_until)) order by s.premium_until desc)
      from (select * from public.wp_subscriptions where premium_until > now() order by premium_until desc limit 100) s
      join auth.users u on u.id = s.user_id), '[]'::jsonb),
    'users', (select count(*) from auth.users),
    'revenue_month', coalesce((select sum(amount) from public.wp_payments where status = 'approved' and source = 'transfer' and decided_at >= date_trunc('month', now())), 0),
    'revenue_total', coalesce((select sum(amount) from public.wp_payments where status = 'approved' and source = 'transfer'), 0)
  );
end $$;

create or replace function public.wp_admin_decide(p_id uuid, p_approve boolean) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare r public.wp_payments; base timestamptz; new_until timestamptz;
begin
  if not public.wp_is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  select * into r from public.wp_payments where id = p_id for update;
  if not found then raise exception 'not_found' using errcode = '22023'; end if;
  if r.status <> 'pending' then raise exception 'already_decided' using errcode = '22023'; end if;
  if p_approve then
    select greatest(now(), coalesce((select s.premium_until from public.wp_subscriptions s where s.user_id = r.user_id), now())) into base;
    new_until := base + (interval '30 days' * r.months);
    insert into public.wp_subscriptions (user_id, premium_until) values (r.user_id, new_until)
      on conflict (user_id) do update set premium_until = excluded.premium_until, updated_at = now();
    update public.wp_payments set status = 'approved', decided_at = now() where id = r.id;
    return jsonb_build_object('ok', true, 'until', public.wp_ms(new_until));
  end if;
  update public.wp_payments set status = 'rejected', decided_at = now() where id = r.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.wp_admin_grant(p_email text, p_months int) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid; em text; base timestamptz; new_until timestamptz;
begin
  if not public.wp_is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_months is null or p_months < 1 or p_months > 24 then raise exception 'bad_months' using errcode = '22023'; end if;
  select u.id, u.email into uid, em from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1;
  if uid is null then raise exception 'user_not_found' using errcode = '22023'; end if;
  select greatest(now(), coalesce((select s.premium_until from public.wp_subscriptions s where s.user_id = uid), now())) into base;
  new_until := base + (interval '30 days' * p_months);
  insert into public.wp_subscriptions (user_id, premium_until) values (uid, new_until)
    on conflict (user_id) do update set premium_until = excluded.premium_until, updated_at = now();
  insert into public.wp_payments (user_id, email, months, amount, ref, source, status, decided_at, method)
  values (uid, coalesce(em, ''), case when p_months in (1,3,6,12) then p_months else 1 end, 0,
          'MAN-' || upper(substr(md5(gen_random_uuid()::text), 1, 6)), 'manual', 'approved', now(), 'Diaktifkan pemilik');
  return jsonb_build_object('ok', true, 'email', em, 'until', public.wp_ms(new_until));
end $$;

create or replace function public.wp_admin_revoke(p_email text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid; n int;
begin
  if not public.wp_is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  select u.id into uid from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1;
  if uid is null then raise exception 'user_not_found' using errcode = '22023'; end if;
  update public.wp_subscriptions set premium_until = now(), updated_at = now() where user_id = uid;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

create or replace function public.wp_admin_set_billing(p_info jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not public.wp_is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_info is null or jsonb_typeof(p_info) <> 'object' or length(p_info::text) > 2000 then raise exception 'bad_info' using errcode = '22023'; end if;
  update public.wp_billing set info = p_info, updated_at = now() where id = 1;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.wp_is_admin(), public.wp_ms(timestamptz), public.wp_my_plan(), public.wp_request_premium(int, text, text, text),
  public.wp_cancel_request(uuid), public.wp_admin_overview(), public.wp_admin_decide(uuid, boolean), public.wp_admin_grant(text, int),
  public.wp_admin_revoke(text), public.wp_admin_set_billing(jsonb) from public, anon, authenticated;
grant execute on function public.wp_is_admin(), public.wp_ms(timestamptz), public.wp_my_plan(), public.wp_request_premium(int, text, text, text),
  public.wp_cancel_request(uuid), public.wp_admin_overview(), public.wp_admin_decide(uuid, boolean), public.wp_admin_grant(text, int),
  public.wp_admin_revoke(text), public.wp_admin_set_billing(jsonb) to authenticated;

-- Jadikan akun Anda sebagai pemilik (ganti emailnya, jalankan sekali setelah Anda mendaftar):
-- insert into public.wp_admins (user_id) select id from auth.users where lower(email) = lower('EMAIL-ANDA@contoh.com') on conflict do nothing;
