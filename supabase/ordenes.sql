-- ============================================================================
--  MENÚ DIGITAL · ÓRDENES CON TICKET (plan Negocio y Pro)
--  Se ejecuta después de menu.sql. Se puede repetir sin problema.
--
--  Cómo atiende cada restaurante (lo elige en su panel):
--    modo_pedido = 'whatsapp'  → el pedido sale armado a WhatsApp (como antes; todos los planes)
--    modo_pedido = 'ticket'    → el pedido entra a la pantalla de pedidos del restaurante y el
--                                cliente recibe un ticket (A-023) que se actualiza en vivo
--    pago_momento = 'antes'    → paga en caja y luego se prepara (comidas rápidas, plazoletas)
--    pago_momento = 'despues'  → se prepara de una y paga al recoger o al recibir
--    En la mesa siempre se abre una cuenta: se piden varias rondas y se paga al final.
--  Datos del cliente: solo nombre (y teléfono/dirección en domicilios). Se borran a los 30 días.
-- ============================================================================

alter table public.mn_negocios add column if not exists modo_pedido text not null default 'whatsapp';
alter table public.mn_negocios add column if not exists pago_momento text not null default 'antes';
alter table public.mn_negocios add column if not exists metodos text[] not null default '{efectivo}';
alter table public.mn_negocios add column if not exists pago_info text not null default '';
alter table public.mn_negocios add column if not exists prefijo text not null default 'A';
alter table public.mn_negocios drop constraint if exists mn_modo_chk;
alter table public.mn_negocios add constraint mn_modo_chk check (modo_pedido in ('whatsapp','ticket') and pago_momento in ('antes','despues')
  and metodos <@ array['efectivo','datafono','nequi','transferencia']::text[] and char_length(prefijo) between 1 and 2 and char_length(pago_info) <= 200);

create table if not exists public.mn_cuentas (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references public.mn_negocios(id) on delete cascade,
  mesa text not null,
  abierta boolean not null default true,
  pide_cuenta boolean not null default false,
  metodo text not null default '',
  creado timestamptz not null default now(),
  cerrada timestamptz
);
create index if not exists mn_cuentas_neg on public.mn_cuentas(negocio_id, abierta);

alter table public.mn_pedidos add column if not exists estado text not null default 'whatsapp';
alter table public.mn_pedidos add column if not exists numero int;
alter table public.mn_pedidos add column if not exists codigo text;
alter table public.mn_pedidos add column if not exists pagado boolean not null default false;
alter table public.mn_pedidos add column if not exists metodo text not null default '';
alter table public.mn_pedidos add column if not exists nombre text not null default '';
alter table public.mn_pedidos add column if not exists telefono text not null default '';
alter table public.mn_pedidos add column if not exists direccion text not null default '';
alter table public.mn_pedidos add column if not exists nota text not null default '';
alter table public.mn_pedidos add column if not exists cuenta_id uuid references public.mn_cuentas(id) on delete set null;
alter table public.mn_pedidos add column if not exists actualizado timestamptz not null default now();
alter table public.mn_pedidos drop constraint if exists mn_estado_chk;
alter table public.mn_pedidos add constraint mn_estado_chk check (estado in ('whatsapp','por_cobrar','nuevo','preparando','listo','entregado','cancelado'));
create unique index if not exists mn_pedidos_codigo on public.mn_pedidos(codigo) where codigo is not null;
create index if not exists mn_pedidos_activos on public.mn_pedidos(negocio_id, estado, creado);

alter table public.mn_cuentas enable row level security;
drop policy if exists "mn_cuentas_dueno" on public.mn_cuentas;
create policy "mn_cuentas_dueno" on public.mn_cuentas for select to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));
drop policy if exists "mn_ped_dueno_editar" on public.mn_pedidos;
create policy "mn_ped_dueno_editar" on public.mn_pedidos for update to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()))
  with check (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));
grant select on public.mn_cuentas to authenticated;
grant update (estado, pagado, metodo) on public.mn_pedidos to authenticated;
grant all on public.mn_cuentas to service_role;

create or replace function public.mn_ped_tocar() returns trigger language plpgsql as $$
begin new.actualizado := now(); if new.estado = 'nuevo' and old.estado = 'por_cobrar' then new.pagado := true; end if; return new; end $$;
drop trigger if exists mn_ped_tocar on public.mn_pedidos;
create trigger mn_ped_tocar before update on public.mn_pedidos for each row execute function public.mn_ped_tocar();

-- El modo ticket es del plan Negocio en adelante
create or replace function public.mn_neg_plan() returns trigger language plpgsql security definer set search_path = public as $$
declare nv text;
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and tg_op = 'UPDATE' then
    nv := public.mn_nivel_de(new.id);
    if nv = 'esencial' then new.acepta_mesa := false; new.acepta_domicilio := false; new.mesas := 0; new.modo_pedido := 'whatsapp'; end if;
    if nv <> 'pro' then new.ingles := false; end if;
  end if;
  return new;
end $$;

-- ── Crear pedido (whatsapp o ticket) ─────────────────────────────────────────
drop function if exists public.mn_pedido(text, text, text, jsonb);
create or replace function public.mn_pedido(p_slug text, p_tipo text, p_mesa text, p_items jsonb, p_cliente jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n mn_negocios; nv text; it jsonb; pl mn_platos; cant int; pu bigint; tot bigint := 0; lst jsonb := '[]'::jsonb; ex jsonb; extra bigint;
  ahora time; ticket boolean; v_num int; v_cod text; v_est text; v_cta uuid; v_met text; v_mesa text := left(coalesce(p_mesa, ''), 10);
begin
  select * into n from mn_negocios where slug = p_slug and publicado and public.saas_vigente(activo_hasta) for update;
  if not found then raise exception 'Este menú no está disponible.'; end if;
  nv := public.mn_nivel_de(n.id);
  if p_tipo not in ('llevar','mesa','domicilio') then raise exception 'Tipo de pedido no válido.'; end if;
  if p_tipo = 'mesa' and (nv = 'esencial' or not n.acepta_mesa) then raise exception 'Este negocio no recibe pedidos en mesa.'; end if;
  if p_tipo = 'domicilio' and (nv = 'esencial' or not n.acepta_domicilio) then raise exception 'Este negocio no hace domicilios.'; end if;
  if p_tipo = 'llevar' and not n.acepta_llevar then raise exception 'Este negocio no recibe pedidos para llevar.'; end if;
  if p_tipo = 'mesa' and v_mesa = '' then raise exception 'Falta el número de la mesa.'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 60 then raise exception 'El pedido está vacío.'; end if;
  if (select count(*) from mn_pedidos where negocio_id = n.id and creado > now() - interval '1 minute') > 30 then raise exception 'Demasiados pedidos seguidos. Intenta en un momento.'; end if;
  ahora := (now() at time zone 'America/Bogota')::time;
  for it in select * from jsonb_array_elements(p_items) loop
    select * into pl from mn_platos where id = (it->>'id')::uuid and negocio_id = n.id and not oculto and not agotado;
    if not found then raise exception 'Un plato de tu pedido ya no está disponible. Revisa el carrito.'; end if;
    cant := greatest(1, least(50, coalesce((it->>'cant')::int, 1)));
    pu := pl.precio;
    if nv = 'pro' and pl.precio_promo is not null and (pl.promo_desde is null or pl.promo_hasta is null
        or (pl.promo_desde <= pl.promo_hasta and ahora between pl.promo_desde and pl.promo_hasta)
        or (pl.promo_desde > pl.promo_hasta and (ahora >= pl.promo_desde or ahora <= pl.promo_hasta))) then pu := pl.precio_promo; end if;
    extra := 0; ex := '[]'::jsonb;
    if nv <> 'esencial' and jsonb_typeof(it->'ops') = 'array' then
      select coalesce(sum(o.p), 0), coalesce(jsonb_agg(jsonb_build_object('g', o.g, 'n', o.n)), '[]'::jsonb) into extra, ex
      from (select x->>'g' g, x->>'n' n, (select (oo->>'p')::bigint from jsonb_array_elements(pl.opciones) gg, jsonb_array_elements(gg->'items') oo
                                         where gg->>'nombre' = x->>'g' and oo->>'n' = x->>'n' limit 1) p
            from jsonb_array_elements(it->'ops') x limit 20) o where o.p is not null;
    end if;
    tot := tot + (pu + extra) * cant;
    lst := lst || jsonb_build_object('id', pl.id, 'nombre', pl.nombre, 'cant', cant, 'precio', pu + extra, 'ops', ex, 'nota', left(coalesce(it->>'nota', ''), 120));
  end loop;
  if p_tipo = 'domicilio' then
    if tot < n.pedido_minimo then raise exception 'El pedido mínimo para domicilio es de $%.', to_char(n.pedido_minimo, 'FM999G999G999'); end if;
    tot := tot + n.costo_domicilio;
  end if;

  ticket := n.modo_pedido = 'ticket' and nv <> 'esencial';
  if not ticket then
    insert into mn_pedidos (negocio_id, tipo, mesa, total, items) values (n.id, p_tipo, v_mesa, tot, lst);
    return jsonb_build_object('total', tot, 'items', lst, 'domicilio', case when p_tipo = 'domicilio' then n.costo_domicilio else 0 end);
  end if;

  if coalesce(trim(p_cliente->>'nombre'), '') = '' then raise exception 'Escribe tu nombre para llamarte cuando esté listo.'; end if;
  if p_tipo = 'domicilio' and (coalesce(trim(p_cliente->>'direccion'), '') = '' or coalesce(trim(p_cliente->>'telefono'), '') = '') then raise exception 'Para domicilio necesitamos dirección y teléfono.'; end if;
  v_met := coalesce(p_cliente->>'metodo', '');
  if v_met <> '' and not (v_met = any(n.metodos)) then v_met := ''; end if;
  select coalesce(max(numero), 0) + 1 into v_num from mn_pedidos
    where negocio_id = n.id and numero is not null and (creado at time zone 'America/Bogota')::date = (now() at time zone 'America/Bogota')::date;
  v_cod := left(replace(gen_random_uuid()::text, '-', ''), 16);
  if p_tipo = 'mesa' then
    select id into v_cta from mn_cuentas where negocio_id = n.id and mesa = v_mesa and abierta order by creado desc limit 1;
    if v_cta is null then insert into mn_cuentas (negocio_id, mesa) values (n.id, v_mesa) returning id into v_cta; end if;
    v_est := 'nuevo';
  else
    v_est := case when n.pago_momento = 'antes' then 'por_cobrar' else 'nuevo' end;
  end if;
  insert into mn_pedidos (negocio_id, tipo, mesa, total, items, estado, numero, codigo, metodo, nombre, telefono, direccion, nota, cuenta_id)
  values (n.id, p_tipo, v_mesa, tot, lst, v_est, v_num, v_cod, v_met, left(trim(p_cliente->>'nombre'), 40),
          case when p_tipo = 'domicilio' then left(coalesce(p_cliente->>'telefono', ''), 20) else '' end,
          case when p_tipo = 'domicilio' then left(coalesce(p_cliente->>'direccion', ''), 160) else '' end,
          left(coalesce(p_cliente->>'nota', ''), 200), v_cta);
  return jsonb_build_object('total', tot, 'items', lst, 'domicilio', case when p_tipo = 'domicilio' then n.costo_domicilio else 0 end,
    'codigo', v_cod, 'numero', v_num, 'ticket', n.prefijo || '-' || lpad(v_num::text, 3, '0'), 'estado', v_est);
end $$;
revoke all on function public.mn_pedido(text, text, text, jsonb, jsonb) from public;
grant execute on function public.mn_pedido(text, text, text, jsonb, jsonb) to anon, authenticated;

-- ── Ticket del cliente (por su código secreto) ───────────────────────────────
create or replace function public.mn_ticket(p_codigo text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare p mn_pedidos; n mn_negocios; c mn_cuentas; r jsonb; ped jsonb := null;
begin
  select * into p from mn_pedidos where codigo = p_codigo and creado > now() - interval '3 days';
  if not found then return null; end if;
  select * into n from mn_negocios where id = p.negocio_id;
  r := jsonb_build_object('negocio', jsonb_build_object('nombre', n.nombre, 'slug', n.slug, 'foto_url', n.foto_url, 'color_marca', n.color_marca, 'fuente', n.fuente,
      'whatsapp', n.whatsapp, 'pago_info', n.pago_info, 'metodos', to_jsonb(n.metodos), 'pago_momento', n.pago_momento),
    'pedido', jsonb_build_object('ticket', n.prefijo || '-' || lpad(p.numero::text, 3, '0'), 'estado', p.estado, 'tipo', p.tipo, 'mesa', p.mesa, 'total', p.total,
      'items', p.items, 'pagado', p.pagado, 'metodo', p.metodo, 'nombre', split_part(p.nombre, ' ', 1), 'creado', p.creado, 'actualizado', p.actualizado,
      'antes', (select count(*) from mn_pedidos q where q.negocio_id = p.negocio_id and q.estado in ('nuevo','preparando') and q.creado < p.creado and q.creado > now() - interval '12 hours')));
  if p.cuenta_id is not null then
    select * into c from mn_cuentas where id = p.cuenta_id;
    select jsonb_agg(jsonb_build_object('ticket', n.prefijo || '-' || lpad(q.numero::text, 3, '0'), 'estado', q.estado, 'total', q.total, 'items', q.items, 'creado', q.creado) order by q.creado), null
      into ped from mn_pedidos q where q.cuenta_id = c.id and q.estado <> 'cancelado';
    r := r || jsonb_build_object('cuenta', jsonb_build_object('mesa', c.mesa, 'abierta', c.abierta, 'pide_cuenta', c.pide_cuenta, 'metodo', c.metodo,
      'total', (select coalesce(sum(total), 0) from mn_pedidos where cuenta_id = c.id and estado <> 'cancelado'), 'pedidos', coalesce(ped, '[]'::jsonb)));
  end if;
  return r;
end $$;
revoke all on function public.mn_ticket(text) from public;
grant execute on function public.mn_ticket(text) to anon, authenticated;

create or replace function public.mn_pedir_cuenta(p_codigo text, p_metodo text) returns boolean
language plpgsql security definer set search_path = public as $$
declare cid uuid; mets text[];
begin
  select p.cuenta_id, n.metodos into cid, mets from mn_pedidos p join mn_negocios n on n.id = p.negocio_id where p.codigo = p_codigo;
  if cid is null then raise exception 'Este pedido no tiene una cuenta de mesa abierta.'; end if;
  update mn_cuentas set pide_cuenta = true, metodo = case when p_metodo = any(mets) then p_metodo else '' end where id = cid and abierta;
  return found;
end $$;
revoke all on function public.mn_pedir_cuenta(text, text) from public;
grant execute on function public.mn_pedir_cuenta(text, text) to anon, authenticated;

-- ── Para el restaurante ──────────────────────────────────────────────────────
create or replace function public.mn_cerrar_cuenta(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from mn_cuentas c join mn_negocios n on n.id = c.negocio_id where c.id = p_id and n.user_id = auth.uid()) then raise exception 'Sin permiso.'; end if;
  update mn_pedidos set pagado = true, estado = case when estado in ('cancelado') then estado else 'entregado' end where cuenta_id = p_id;
  update mn_cuentas set abierta = false, cerrada = now() where id = p_id;
  return true;
end $$;
revoke all on function public.mn_cerrar_cuenta(uuid) from public, anon;
grant execute on function public.mn_cerrar_cuenta(uuid) to authenticated;

-- Limpieza diaria: datos del cliente fuera a los 30 días; cuentas olvidadas se cierran al día siguiente
create or replace function public.mn_limpiar() returns void language sql security definer set search_path = public as $$
  update mn_pedidos set nombre = '', telefono = '', direccion = '', nota = '' where creado < now() - interval '30 days' and (nombre <> '' or telefono <> '' or direccion <> '' or nota <> '');
  update mn_cuentas set abierta = false, cerrada = now() where abierta and creado < now() - interval '20 hours';
$$;
revoke all on function public.mn_limpiar() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('mn-limpieza', '15 8 * * *', 'select public.mn_limpiar()');
  end if;
end $$;

-- Las estadísticas no cuentan pedidos cancelados
create or replace function public.mn_estadisticas(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare nid uuid; nv text; r jsonb;
begin
  select id into nid from mn_negocios where user_id = auth.uid();
  if nid is null then raise exception 'Sin negocio.'; end if;
  nv := public.mn_nivel_de(nid);
  if nv = 'esencial' then raise exception 'Las estadísticas están disponibles desde el plan Negocio.'; end if;
  with p as (select * from mn_pedidos where negocio_id = nid and estado <> 'cancelado' and (creado at time zone 'America/Bogota')::date between p_desde and p_hasta)
  select jsonb_build_object(
    'nivel', nv,
    'visitas', coalesce((select sum(n) from mn_visitas where negocio_id = nid and dia between p_desde and p_hasta), 0),
    'pedidos', (select count(*) from p),
    'total', coalesce((select sum(total) from p), 0),
    'por_tipo', coalesce((select jsonb_object_agg(tipo, c) from (select tipo, count(*) c from p group by tipo) t), '{}'::jsonb),
    'top', coalesce((select jsonb_agg(x order by (x->>'cant')::int desc) from (
        select jsonb_build_object('nombre', i->>'nombre', 'cant', sum((i->>'cant')::int), 'valor', sum((i->>'cant')::int * (i->>'precio')::bigint)) x
        from p, jsonb_array_elements(p.items) i group by i->>'nombre' order by sum((i->>'cant')::int) desc limit 10) t), '[]'::jsonb),
    'por_dia', coalesce((select jsonb_agg(jsonb_build_object('dia', d, 'visitas', v, 'pedidos', pe) order by d) from (
        select g::date d, coalesce((select n from mn_visitas where negocio_id = nid and dia = g::date), 0) v,
          (select count(*) from p where (p.creado at time zone 'America/Bogota')::date = g::date) pe
        from generate_series(p_desde, p_hasta, interval '1 day') g) t), '[]'::jsonb)
  ) into r;
  return r;
end $$;
