-- ============================================================================
-- Aqua Club — v16: bilheteira (Natal / Réveillon)
-- SQL Editor → New query → colar TUDO → Run. Pode correr várias vezes.
-- O cliente declara o pagamento; só o admin valida e liberta o QR/PDF.
-- A equipa faz scan à entrada para ver os dados e o sítio certo.
-- ============================================================================

create table if not exists public.tickets (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  token text not null unique,
  event_id text not null,
  event_title text not null,
  event_when text not null,
  event_place text not null,
  customer_user_id uuid not null references auth.users(id) on delete cascade,
  customer_name text not null,
  customer_email text,
  customer_phone text not null,
  qty_adulto int not null default 0 check (qty_adulto >= 0 and qty_adulto <= 40),
  qty_ate16 int not null default 0 check (qty_ate16 >= 0 and qty_ate16 <= 40),
  qty_ate6 int not null default 0 check (qty_ate6 >= 0 and qty_ate6 <= 40),
  unit_adulto numeric(12,2) not null default 2500,
  unit_ate16 numeric(12,2) not null default 1200,
  unit_ate6 numeric(12,2) not null default 600,
  total_mzn numeric(12,2) not null check (total_mzn > 0),
  payment_method text,
  payment_ref text,
  status text not null default 'declared'
    check (status in ('declared', 'approved', 'used', 'rejected')),
  qr_payload text,
  note text,
  approved_at timestamptz,
  approved_by uuid,
  scanned_at timestamptz,
  scanned_by uuid,
  created_at timestamptz not null default now()
);

create index if not exists tickets_user_idx on public.tickets (customer_user_id, created_at desc);
create index if not exists tickets_status_idx on public.tickets (status, created_at desc);
create index if not exists tickets_token_idx on public.tickets (token);
create index if not exists tickets_event_idx on public.tickets (event_id);

alter table public.tickets enable row level security;

drop policy if exists tickets_own_read on public.tickets;
drop policy if exists tickets_own_ins on public.tickets;
drop policy if exists tickets_staff_read on public.tickets;
drop policy if exists tickets_staff_upd on public.tickets;

create policy tickets_own_read on public.tickets
  for select to authenticated
  using (customer_user_id = auth.uid() or public.is_staff());

create policy tickets_own_ins on public.tickets
  for insert to authenticated
  with check (customer_user_id = auth.uid() and status = 'declared');

create policy tickets_staff_upd on public.tickets
  for update to authenticated
  using (public.is_staff())
  with check (public.is_staff());

grant select, insert, update on public.tickets to authenticated;

create or replace function public.ticket_code()
returns text language plpgsql as $$
declare c text;
begin
  loop
    c := 'AQ-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    exit when not exists (select 1 from public.tickets t where t.code = c);
  end loop;
  return c;
end $$;

create or replace function public.declare_ticket(
  p_event_id text,
  p_event_title text,
  p_event_when text,
  p_event_place text,
  p_qty_adulto int,
  p_qty_ate16 int,
  p_qty_ate6 int,
  p_payment_method text
)
returns public.tickets
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  nm text; em text; ph text;
  a int := greatest(0, coalesce(p_qty_adulto, 0));
  t16 int := greatest(0, coalesce(p_qty_ate16, 0));
  t6 int := greatest(0, coalesce(p_qty_ate6, 0));
  tot numeric(12,2);
  row public.tickets;
begin
  if me is null then raise exception 'Inicie sessão para comprar bilhetes.'; end if;
  if public.is_staff() then raise exception 'Contas da equipa não compram bilhetes aqui.'; end if;
  if a + t16 + t6 < 1 then raise exception 'Indique pelo menos uma pessoa.'; end if;
  if a + t16 + t6 > 40 then raise exception 'Máximo 40 pessoas por compra.'; end if;
  if p_event_id not in ('natal-2026', 'reveillon-2026') then
    raise exception 'Este evento não está à venda.';
  end if;
  if coalesce(p_payment_method, '') not in ('mpesa', 'emola') then
    raise exception 'Escolha M-Pesa ou e-Mola.';
  end if;

  select c.name, c.email, c.phone into nm, em, ph
    from public.customers c where c.user_id = me;
  if nm is null or length(trim(nm)) < 2 then
    raise exception 'Complete o cadastro (nome) antes de comprar.';
  end if;
  if ph is null or length(regexp_replace(ph, '\D', '', 'g')) < 9 then
    raise exception 'Complete o cadastro (telemóvel) antes de comprar.';
  end if;

  tot := a * 2500 + t16 * 1200 + t6 * 600;

  insert into public.tickets (
    code, token, event_id, event_title, event_when, event_place,
    customer_user_id, customer_name, customer_email, customer_phone,
    qty_adulto, qty_ate16, qty_ate6, total_mzn, payment_method, status
  ) values (
    public.ticket_code(),
    replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
    p_event_id, p_event_title, p_event_when, p_event_place,
    me, nm, em, ph,
    a, t16, t6, tot, p_payment_method, 'declared'
  ) returning * into row;
  return row;
end $$;

create or replace function public.approve_ticket(p_id uuid)
returns public.tickets
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  row public.tickets;
  payload text;
begin
  if not public.is_admin() then raise exception 'Só o administrador valida pagamentos de bilhetes.'; end if;
  select * into row from public.tickets where id = p_id for update;
  if not found then raise exception 'Bilhete não encontrado.'; end if;
  if row.status = 'rejected' then raise exception 'Este bilhete foi recusado.'; end if;
  if row.status = 'used' then return row; end if;

  payload := json_build_object(
    'v', 1,
    'club', 'Aqua Club',
    'code', row.code,
    'token', row.token,
    'event', row.event_id,
    'title', row.event_title,
    'when', row.event_when,
    'place', row.event_place,
    'name', row.customer_name,
    'email', row.customer_email,
    'phone', row.customer_phone,
    'adulto', row.qty_adulto,
    'ate16', row.qty_ate16,
    'ate6', row.qty_ate6,
    'total', row.total_mzn,
    'pay', row.payment_method
  )::text;

  update public.tickets set
    status = 'approved',
    qr_payload = payload,
    approved_at = coalesce(approved_at, now()),
    approved_by = me
  where id = p_id
  returning * into row;
  return row;
end $$;

create or replace function public.reject_ticket(p_id uuid)
returns public.tickets
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); row public.tickets;
begin
  if not public.is_admin() then raise exception 'Só o administrador recusa bilhetes.'; end if;
  update public.tickets
     set status = 'rejected'
   where id = p_id and status = 'declared'
  returning * into row;
  if not found then raise exception 'Não foi possível recusar (já validado ou inexistente).'; end if;
  return row;
end $$;

create or replace function public.scan_ticket(p_token text)
returns public.tickets
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  raw text := trim(coalesce(p_token, ''));
  tok text;
  row public.tickets;
begin
  if not public.is_staff() then raise exception 'Só a equipa faz scan.'; end if;
  if raw = '' then raise exception 'QR vazio.'; end if;
  tok := raw;
  begin
    if left(raw, 1) = '{' then
      tok := coalesce((raw::json ->> 'token'), (raw::json ->> 'code'), raw);
    end if;
  exception when others then tok := raw; end;

  select * into row from public.tickets
   where token = tok or code = upper(tok) or code = tok
   limit 1;
  if not found then raise exception 'QR inválido — bilhete não existe.'; end if;
  if row.status = 'rejected' then raise exception 'Este bilhete foi recusado.'; end if;
  if row.status = 'declared' then raise exception 'Pagamento ainda não validado pelo administrador.'; end if;

  if row.status = 'approved' then
    update public.tickets set
      status = 'used',
      scanned_at = now(),
      scanned_by = me
    where id = row.id
    returning * into row;
  end if;
  return row;
end $$;

grant execute on function public.declare_ticket(text, text, text, text, int, int, int, text) to authenticated;
grant execute on function public.approve_ticket(uuid) to authenticated;
grant execute on function public.reject_ticket(uuid) to authenticated;
grant execute on function public.scan_ticket(text) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tickets'
  ) then
    execute 'alter publication supabase_realtime add table public.tickets';
  end if;
exception when others then
  raise notice 'Realtime: %', sqlerrm;
end $$;
