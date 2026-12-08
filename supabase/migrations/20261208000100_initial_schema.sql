-- Depot Damai initial schema
create extension if not exists pgcrypto;

create table public.user_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'admin' check (role in ('admin','staff')),
  created_at timestamptz not null default now()
);
create or replace function public.is_staff()
returns boolean language sql stable security invoker set search_path = ''
as $$ select exists(select 1 from public.user_roles r where r.user_id = (select auth.uid()) and r.role in ('admin','staff')) $$;
create or replace function public.is_admin()
returns boolean language sql stable security invoker set search_path = ''
as $$ select exists(select 1 from public.user_roles r where r.user_id = (select auth.uid()) and r.role = 'admin') $$;

create table public.business_settings (
 id boolean primary key default true check (id),
 business_name text not null default 'Depot Damai',
 whatsapp_number text not null default '',
 address text not null default '',
 description text not null default '',
 opening_hours text not null default '',
 updated_at timestamptz not null default now()
);
insert into public.business_settings(id) values(true) on conflict do nothing;

create table public.members (
 id uuid primary key default gen_random_uuid(),
 member_code text unique,
 name text not null,
 phone text not null,
 address text not null default '',
 notes text not null default '',
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index members_name_idx on public.members using gin (to_tsvector('simple', name));
create index members_phone_idx on public.members(phone);

create table public.products (
 id uuid primary key default gen_random_uuid(),
 name text not null,
 description text not null default '',
 unit text not null default 'galon',
 price numeric(14,2) not null default 0 check(price >= 0),
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);

create table public.inventory (
 id boolean primary key default true check(id),
 total_gallons integer not null default 0 check(total_gallons >= 0),
 updated_at timestamptz not null default now()
);
insert into public.inventory(id) values(true) on conflict do nothing;

create table public.sales (
 id uuid primary key default gen_random_uuid(),
 invoice_number text unique not null default ('DD-' || to_char(now(),'YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6))),
 member_id uuid references public.members(id) on delete set null,
 transaction_type text not null default 'refill' check(transaction_type in ('refill','gallon_sale','other')),
 total numeric(14,2) not null default 0 check(total >= 0),
 paid numeric(14,2) not null default 0 check(paid >= 0),
 payment_method text not null default 'cash' check(payment_method in ('cash','transfer','qris','other')),
 notes text not null default '',
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create table public.sale_items (
 id uuid primary key default gen_random_uuid(),
 sale_id uuid not null references public.sales(id) on delete cascade,
 product_id uuid references public.products(id) on delete set null,
 product_name text not null,
 quantity numeric(12,2) not null check(quantity > 0),
 unit_price numeric(14,2) not null check(unit_price >= 0),
 subtotal numeric(14,2) generated always as (quantity * unit_price) stored
);

create table public.gallon_loans (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.members(id) on delete restrict,
 quantity integer not null check(quantity > 0),
 returned_quantity integer not null default 0 check(returned_quantity >= 0 and returned_quantity <= quantity),
 notes text not null default '',
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index gallon_loans_member_idx on public.gallon_loans(member_id, created_at desc);

create table public.gallon_returns (
 id uuid primary key default gen_random_uuid(),
 loan_id uuid not null references public.gallon_loans(id) on delete restrict,
 quantity integer not null check(quantity > 0),
 notes text not null default '',
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);

create table public.stock_movements (
 id uuid primary key default gen_random_uuid(),
 movement_type text not null check(movement_type in ('initial','loan','return','adjustment','purchase')),
 quantity integer not null check(quantity <> 0),
 reference_id uuid,
 notes text not null default '',
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);

create table public.online_orders (
 id uuid primary key default gen_random_uuid(),
 order_number text unique not null default ('ORD-' || to_char(now(),'YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6))),
 customer_name text not null,
 phone text not null,
 address text not null default '',
 items jsonb not null default '[]'::jsonb,
 notes text not null default '',
 status text not null default 'new' check(status in ('new','confirmed','delivering','completed','cancelled')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);

-- Atomic initial stock update
create or replace function public.set_initial_stock(p_quantity integer, p_notes text default '')
returns void language plpgsql security invoker set search_path = ''
as $$
begin
 if not public.is_admin() then raise exception 'Admin access required'; end if;
 if p_quantity < 0 then raise exception 'Stock cannot be negative'; end if;
 update public.inventory set total_gallons=p_quantity, updated_at=now() where id=true;
 insert into public.stock_movements(movement_type,quantity,notes,created_by)
 values('initial',p_quantity,coalesce(p_notes,''),(select auth.uid()));
end $$;

create or replace function public.create_gallon_loan(p_member_id uuid,p_quantity integer,p_notes text default '')
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare v_id uuid;
begin
 if not public.is_staff() then raise exception 'Staff access required'; end if;
 if p_quantity <= 0 then raise exception 'Quantity must be positive'; end if;
 update public.inventory set total_gallons=total_gallons-p_quantity,updated_at=now()
 where id=true and total_gallons >= p_quantity;
 if not found then raise exception 'Insufficient available gallon stock'; end if;
 insert into public.gallon_loans(member_id,quantity,notes,created_by)
 values(p_member_id,p_quantity,coalesce(p_notes,''),(select auth.uid())) returning id into v_id;
 insert into public.stock_movements(movement_type,quantity,reference_id,notes,created_by)
 values('loan',-p_quantity,v_id,coalesce(p_notes,''),(select auth.uid()));
 return v_id;
end $$;

create or replace function public.return_gallons(p_loan_id uuid,p_quantity integer,p_notes text default '')
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare v_return_id uuid; v_remaining integer;
begin
 if not public.is_staff() then raise exception 'Staff access required'; end if;
 if p_quantity <= 0 then raise exception 'Quantity must be positive'; end if;
 select quantity-returned_quantity into v_remaining from public.gallon_loans where id=p_loan_id for update;
 if not found then raise exception 'Loan not found'; end if;
 if p_quantity > v_remaining then raise exception 'Return quantity exceeds outstanding loan'; end if;
 update public.gallon_loans set returned_quantity=returned_quantity+p_quantity where id=p_loan_id;
 update public.inventory set total_gallons=total_gallons+p_quantity,updated_at=now() where id=true;
 insert into public.gallon_returns(loan_id,quantity,notes,created_by)
 values(p_loan_id,p_quantity,coalesce(p_notes,''),(select auth.uid())) returning id into v_return_id;
 insert into public.stock_movements(movement_type,quantity,reference_id,notes,created_by)
 values('return',p_quantity,v_return_id,coalesce(p_notes,''),(select auth.uid()));
 return v_return_id;
end $$;

create or replace function public.create_stock_adjustment(p_delta integer,p_notes text)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
 if not public.is_admin() then raise exception 'Admin access required'; end if;
 if p_delta=0 then raise exception 'Adjustment cannot be zero'; end if;
 update public.inventory set total_gallons=total_gallons+p_delta,updated_at=now()
 where id=true and total_gallons+p_delta>=0;
 if not found then raise exception 'Stock cannot be negative'; end if;
 insert into public.stock_movements(movement_type,quantity,notes,created_by)
 values('adjustment',p_delta,coalesce(p_notes,''),(select auth.uid()));
end $$;

create or replace function public.create_sale(p_member_id uuid,p_type text,p_total numeric,p_paid numeric,p_method text,p_items jsonb,p_notes text default '')
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare v_sale uuid; v_item jsonb;
begin
 if not public.is_staff() then raise exception 'Staff access required'; end if;
 if p_total < 0 or p_paid < 0 then raise exception 'Invalid amount'; end if;
 insert into public.sales(member_id,transaction_type,total,paid,payment_method,notes,created_by)
 values(p_member_id,p_type,p_total,p_paid,p_method,coalesce(p_notes,''),(select auth.uid())) returning id into v_sale;
 for v_item in select * from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) loop
  insert into public.sale_items(sale_id,product_id,product_name,quantity,unit_price)
  values(v_sale,nullif(v_item->>'product_id','')::uuid,v_item->>'product_name',(v_item->>'quantity')::numeric,(v_item->>'unit_price')::numeric);
 end loop;
 return v_sale;
end $$;

-- Public users can read public catalog/contact info. Business records are admin/staff only.
alter table public.user_roles enable row level security;
alter table public.business_settings enable row level security;
alter table public.members enable row level security;
alter table public.products enable row level security;
alter table public.inventory enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.gallon_loans enable row level security;
alter table public.gallon_returns enable row level security;
alter table public.stock_movements enable row level security;
alter table public.online_orders enable row level security;

create policy "roles read self or admin" on public.user_roles for select to authenticated using(user_id=(select auth.uid()));
create policy "settings public read" on public.business_settings for select to anon,authenticated using(true);
create policy "settings admin update" on public.business_settings for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy "members staff access" on public.members for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "products public active read" on public.products for select to anon,authenticated using(is_active or public.is_staff());
create policy "products staff manage" on public.products for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "inventory staff read" on public.inventory for select to authenticated using(public.is_staff());
create policy "inventory admin update" on public.inventory for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy "sales staff access" on public.sales for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "sale items staff access" on public.sale_items for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "loans staff access" on public.gallon_loans for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "returns staff access" on public.gallon_returns for all to authenticated using(public.is_staff()) with check(public.is_staff());
create policy "movements admin read" on public.stock_movements for select to authenticated using(public.is_admin());
create policy "orders staff access" on public.online_orders for all to authenticated using(public.is_staff()) with check(public.is_staff());

grant usage on schema public to anon, authenticated;
grant select on public.business_settings, public.products to anon, authenticated;
grant select,insert,update,delete on public.user_roles,public.members,public.products,public.business_settings,public.sales,public.sale_items,public.gallon_loans,public.gallon_returns,public.online_orders to authenticated;
grant select,update on public.inventory to authenticated;
grant select on public.stock_movements to authenticated;
grant execute on function public.create_gallon_loan(uuid,integer,text),public.return_gallons(uuid,integer,text),public.create_stock_adjustment(integer,text),public.create_sale(uuid,text,numeric,numeric,text,jsonb,text),public.set_initial_stock(integer,text) to authenticated;
