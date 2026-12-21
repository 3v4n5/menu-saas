-- ============================================================================
--  MENÚ DIGITAL · PAGO EN LÍNEA CON LA CUENTA DE WOMPI DE CADA RESTAURANTE (plan Pro)
--  Se ejecuta después de ordenes.sql. Se puede repetir sin problema.
--  · El dinero va directo a la cuenta de Wompi del restaurante (nunca pasa por Devans).
--  · El restaurante pega su llave pública y su llave de integridad en su panel.
--    La llave de integridad queda en una tabla que NADIE puede leer desde la web
--    (ni el propio dueño): solo la función de pago del servidor la usa para firmar.
--  · El pago se confirma consultando la transacción directamente a la API de Wompi.
-- ============================================================================

create table if not exists public.mn_wompi (
  negocio_id uuid primary key references public.mn_negocios(id) on delete cascade,
  publica text not null,
  integridad text not null,
  actualizado timestamptz not null default now()
);
alter table public.mn_wompi enable row level security;   -- sin políticas: solo el servidor
revoke all on public.mn_wompi from anon, authenticated;
grant all on public.mn_wompi to service_role;

create table if not exists public.mn_pagos_linea (
  tx text primary key,
  negocio_id uuid references public.mn_negocios(id) on delete cascade,
  referencia text not null,
  monto_centavos bigint,
  estado text,
  aplicado boolean not null default false,
  nota text,
  creado timestamptz not null default now()
);
alter table public.mn_pagos_linea enable row level security;
drop policy if exists "mn_pl_dueno" on public.mn_pagos_linea;
create policy "mn_pl_dueno" on public.mn_pagos_linea for select to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));
grant select on public.mn_pagos_linea to authenticated;
grant all on public.mn_pagos_linea to service_role;

alter table public.mn_negocios add column if not exists pago_en_linea boolean not null default false;
alter table public.mn_cuentas add column if not exists pagada boolean not null default false;
alter table public.mn_negocios drop constraint if exists mn_modo_chk;
alter table public.mn_negocios add constraint mn_modo_chk check (modo_pedido in ('whatsapp','ticket') and pago_momento in ('antes','despues')
  and metodos <@ array['efectivo','datafono','nequi','transferencia']::text[] and char_length(prefijo) between 1 and 2 and char_length(pago_info) <= 200);

-- El dueño no puede encender pago_en_linea a mano: solo al guardar llaves válidas (mn_wompi_guardar)
create or replace function public.mn_neg_plan() returns trigger language plpgsql security definer set search_path = public as $$
declare nv text;
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and tg_op = 'UPDATE' then
    nv := public.mn_nivel_de(new.id);
    if nv = 'esencial' then new.acepta_mesa := false; new.acepta_domicilio := false; new.mesas := 0; new.modo_pedido := 'whatsapp'; end if;
    if nv <> 'pro' then new.ingles := false; end if;
    if coalesce(current_setting('mn.wompi', true), '') <> '1' then new.pago_en_linea := old.pago_en_linea; end if;
  end if;
  return new;
end $$;

create or replace function public.mn_pago_linea_activo(neg uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select n.pago_en_linea and public.mn_nivel_de(n.id) = 'pro' and exists (select 1 from mn_wompi w where w.negocio_id = n.id)
  from mn_negocios n where n.id = neg
$$;
revoke all on function public.mn_pago_linea_activo(uuid) from public, anon;
grant execute on function public.mn_pago_linea_activo(uuid) to authenticated, service_role;

-- ── Para el dueño: conectar, ver estado y desconectar su Wompi ──────────────
create or replace function public.mn_wompi_guardar(p_publica text, p_integridad text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare nid uuid; pub text := trim(coalesce(p_publica, '')); integ text := trim(coalesce(p_integridad, '')); modo text;
begin
  select id into nid from mn_negocios where user_id = auth.uid();
  if nid is null then raise exception 'Sin negocio.'; end if;
  if public.mn_nivel_de(nid) <> 'pro' then raise exception 'El pago en línea está disponible en el plan Pro.'; end if;
  if pub !~ '^pub_(test|prod)_[A-Za-z0-9]{10,80}$' then raise exception 'La llave pública debe empezar por pub_prod_ (o pub_test_ para pruebas).'; end if;
  modo := case when pub like 'pub_test_%' then 'test' else 'prod' end;
  if integ = '' then
    if not exists (select 1 from mn_wompi where negocio_id = nid) then raise exception 'Pega también la llave de integridad.'; end if;
    select integridad into integ from mn_wompi where negocio_id = nid;
  end if;
  if integ !~ ('^' || modo || '_integrity_[A-Za-z0-9]{10,100}$') then
    raise exception 'La llave de integridad debe empezar por %_integrity_ (la misma modalidad que la llave pública).', modo;
  end if;
  insert into mn_wompi (negocio_id, publica, integridad) values (nid, pub, integ)
    on conflict (negocio_id) do update set publica = excluded.publica, integridad = excluded.integridad, actualizado = now();
  perform set_config('mn.wompi', '1', true);
  update mn_negocios set pago_en_linea = true where id = nid;
  return public.mn_wompi_estado();
end $$;
revoke all on function public.mn_wompi_guardar(text, text) from public, anon;
grant execute on function public.mn_wompi_guardar(text, text) to authenticated;

create or replace function public.mn_wompi_estado() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare nid uuid; w mn_wompi; on_ boolean;
begin
  select id, pago_en_linea into nid, on_ from mn_negocios where user_id = auth.uid();
  if nid is null then return jsonb_build_object('conectado', false); end if;
  select * into w from mn_wompi where negocio_id = nid;
  if not found then return jsonb_build_object('conectado', false); end if;
  return jsonb_build_object('conectado', true, 'activo', on_, 'modo', case when w.publica like 'pub_test_%' then 'pruebas' else 'produccion' end,
    'publica', w.publica, 'integridad', '••••' || right(w.integridad, 4), 'actualizado', w.actualizado);
end $$;
revoke all on function public.mn_wompi_estado() from public, anon;
grant execute on function public.mn_wompi_estado() to authenticated;

create or replace function public.mn_wompi_quitar() returns boolean
language plpgsql security definer set search_path = public as $$
declare nid uuid;
begin
  select id into nid from mn_negocios where user_id = auth.uid();
  if nid is null then return false; end if;
  delete from mn_wompi where negocio_id = nid;
  perform set_config('mn.wompi', '1', true);
  update mn_negocios set pago_en_linea = false where id = nid;
  return true;
end $$;
revoke all on function public.mn_wompi_quitar() from public, anon;
grant execute on function public.mn_wompi_quitar() to authenticated;

-- ── Pedido: aceptar 'en_linea' como forma de pago cuando está activo ─────────
create or replace function public.mn_metodo_valido(n mn_negocios, m text) returns text language sql stable security definer set search_path = public as $$
  select case when m = 'en_linea' and public.mn_pago_linea_activo(n.id) then m when m = any(n.metodos) then m else '' end
$$;
revoke all on function public.mn_metodo_valido(mn_negocios, text) from public, anon, authenticated;

-- ── Cuánto se debe cobrar (lo calcula el servidor) ───────────────────────────
-- Referencia: mnp__<id pedido>__<aleatorio>  ó  mnc__<id cuenta>__<aleatorio>
create or replace function public.mn_pago_preparar(p_codigo text, p_cuenta boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare p mn_pedidos; tot bigint; ref text; n mn_negocios;
begin
  select * into p from mn_pedidos where codigo = p_codigo and creado > now() - interval '3 days';
  if not found then raise exception 'No encontramos este pedido.'; end if;
  select * into n from mn_negocios where id = p.negocio_id;
  if not public.mn_pago_linea_activo(n.id) or not public.saas_vigente(n.activo_hasta) then raise exception 'Este restaurante no tiene pago en línea activo.'; end if;
  if p.estado = 'cancelado' then raise exception 'Este pedido fue cancelado.'; end if;
  if p.cuenta_id is not null and (p_cuenta or p.tipo = 'mesa') then
    if exists (select 1 from mn_cuentas where id = p.cuenta_id and (pagada or not abierta)) then raise exception 'Esta cuenta ya está pagada o cerrada.'; end if;
    select coalesce(sum(total), 0) into tot from mn_pedidos where cuenta_id = p.cuenta_id and estado <> 'cancelado' and not pagado;
    ref := 'mnc__' || p.cuenta_id || '__' || left(replace(gen_random_uuid()::text, '-', ''), 10);
  else
    if p.pagado then raise exception 'Este pedido ya está pagado.'; end if;
    tot := p.total; ref := 'mnp__' || p.id || '__' || left(replace(gen_random_uuid()::text, '-', ''), 10);
  end if;
  if tot < 1500 then raise exception 'El valor mínimo para pagar en línea es $1.500.'; end if;
  return jsonb_build_object('negocio_id', n.id, 'referencia', ref, 'centavos', tot * 100);
end $$;
revoke all on function public.mn_pago_preparar(text, boolean) from public, anon, authenticated;
grant execute on function public.mn_pago_preparar(text, boolean) to service_role;

-- ── Aplicar una transacción ya consultada en la API de Wompi (solo el servidor) ──
create or replace function public.mn_pago_aplicar(p_tx jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare v_id text := p_tx->>'id'; v_ref text := p_tx->>'reference'; v_est text := p_tx->>'status';
  v_monto bigint := (p_tx->>'amount_in_cents')::bigint; parte text[]; v_obj uuid; v_neg uuid; debe bigint; ya boolean;
begin
  if v_id is null or v_ref is null then return 'sin datos'; end if;
  parte := string_to_array(v_ref, '__');
  if array_length(parte, 1) <> 3 or parte[1] not in ('mnp','mnc') then return 'referencia ajena'; end if;
  begin v_obj := parte[2]::uuid; exception when others then return 'referencia inválida'; end;
  if parte[1] = 'mnp' then select negocio_id into v_neg from mn_pedidos where id = v_obj;
  else select negocio_id into v_neg from mn_cuentas where id = v_obj; end if;
  if v_neg is null then return 'no existe'; end if;
  insert into mn_pagos_linea (tx, negocio_id, referencia, monto_centavos, estado) values (v_id, v_neg, v_ref, v_monto, v_est)
    on conflict (tx) do update set estado = excluded.estado returning aplicado into ya;
  if v_est <> 'APPROVED' then return 'estado ' || v_est; end if;
  if ya then return 'ya aplicado'; end if;
  if coalesce(p_tx->>'currency', '') <> 'COP' then update mn_pagos_linea set nota = 'moneda' where tx = v_id; return 'moneda'; end if;
  if parte[1] = 'mnp' then
    select total * 100 into debe from mn_pedidos where id = v_obj;
    if v_monto is distinct from debe then update mn_pagos_linea set nota = 'monto no coincide' where tx = v_id; return 'monto'; end if;
    update mn_pedidos set pagado = true, metodo = 'en_linea', estado = case when estado = 'por_cobrar' then 'nuevo' else estado end where id = v_obj;
  else
    select coalesce(sum(total), 0) * 100 into debe from mn_pedidos where cuenta_id = v_obj and estado <> 'cancelado' and not pagado;
    if v_monto is distinct from debe then update mn_pagos_linea set nota = 'monto no coincide' where tx = v_id; return 'monto'; end if;
    update mn_pedidos set pagado = true, metodo = 'en_linea' where cuenta_id = v_obj and estado <> 'cancelado';
    update mn_cuentas set pagada = true, pide_cuenta = true, metodo = 'en_linea' where id = v_obj;
  end if;
  update mn_pagos_linea set aplicado = true, nota = null where tx = v_id;
  return 'pagado';
end $$;
revoke all on function public.mn_pago_aplicar(jsonb) from public, anon, authenticated;
grant execute on function public.mn_pago_aplicar(jsonb) to service_role;

-- Para la función del servidor: datos mínimos del negocio dueño de una referencia
create or replace function public.mn_pago_llaves(p_negocio uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('publica', w.publica, 'integridad', w.integridad, 'activo', public.mn_pago_linea_activo(w.negocio_id))
  from mn_wompi w where w.negocio_id = p_negocio
$$;
revoke all on function public.mn_pago_llaves(uuid) from public, anon, authenticated;
grant execute on function public.mn_pago_llaves(uuid) to service_role;

create or replace function public.mn_negocio_de_ref(p_ref text) returns uuid
language plpgsql stable security definer set search_path = public as $$
declare parte text[] := string_to_array(p_ref, '__'); v uuid; r uuid;
begin
  if array_length(parte, 1) <> 3 then return null; end if;
  begin v := parte[2]::uuid; exception when others then return null; end;
  if parte[1] = 'mnp' then select negocio_id into r from mn_pedidos where id = v;
  elsif parte[1] = 'mnc' then select negocio_id into r from mn_cuentas where id = v; end if;
  return r;
end $$;
revoke all on function public.mn_negocio_de_ref(text) from public, anon, authenticated;
grant execute on function public.mn_negocio_de_ref(text) to service_role;

-- ── Versiones actualizadas (aceptan pago en línea) ──────────────────────────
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
  v_met := public.mn_metodo_valido(n, v_met);
  select coalesce(max(numero), 0) + 1 into v_num from mn_pedidos
    where negocio_id = n.id and numero is not null and (creado at time zone 'America/Bogota')::date = (now() at time zone 'America/Bogota')::date;
  v_cod := left(replace(gen_random_uuid()::text, '-', ''), 16);
  if p_tipo = 'mesa' then
    select id into v_cta from mn_cuentas where negocio_id = n.id and mesa = v_mesa and abierta and not pagada order by creado desc limit 1;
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

create or replace function public.mn_ticket(p_codigo text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare p mn_pedidos; n mn_negocios; c mn_cuentas; r jsonb; ped jsonb := null;
begin
  select * into p from mn_pedidos where codigo = p_codigo and creado > now() - interval '3 days';
  if not found then return null; end if;
  select * into n from mn_negocios where id = p.negocio_id;
  r := jsonb_build_object('negocio', jsonb_build_object('nombre', n.nombre, 'slug', n.slug, 'foto_url', n.foto_url, 'color_marca', n.color_marca, 'fuente', n.fuente,
      'whatsapp', n.whatsapp, 'pago_info', n.pago_info, 'metodos', to_jsonb(n.metodos), 'pago_momento', n.pago_momento, 'en_linea', public.mn_pago_linea_activo(n.id)),
    'pedido', jsonb_build_object('ticket', n.prefijo || '-' || lpad(p.numero::text, 3, '0'), 'estado', p.estado, 'tipo', p.tipo, 'mesa', p.mesa, 'total', p.total,
      'items', p.items, 'pagado', p.pagado, 'metodo', p.metodo, 'nombre', split_part(p.nombre, ' ', 1), 'creado', p.creado, 'actualizado', p.actualizado,
      'antes', (select count(*) from mn_pedidos q where q.negocio_id = p.negocio_id and q.estado in ('nuevo','preparando') and q.creado < p.creado and q.creado > now() - interval '12 hours')));
  if p.cuenta_id is not null then
    select * into c from mn_cuentas where id = p.cuenta_id;
    select jsonb_agg(jsonb_build_object('ticket', n.prefijo || '-' || lpad(q.numero::text, 3, '0'), 'estado', q.estado, 'total', q.total, 'items', q.items, 'creado', q.creado) order by q.creado), null
      into ped from mn_pedidos q where q.cuenta_id = c.id and q.estado <> 'cancelado';
    r := r || jsonb_build_object('cuenta', jsonb_build_object('mesa', c.mesa, 'abierta', c.abierta, 'pide_cuenta', c.pide_cuenta, 'metodo', c.metodo, 'pagada', c.pagada,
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
  update mn_cuentas set pide_cuenta = true, metodo = case when p_metodo = any(mets) or (p_metodo = 'en_linea' and public.mn_pago_linea_activo(negocio_id)) then p_metodo else '' end where id = cid and abierta;
  return found;
end $$;
revoke all on function public.mn_pedir_cuenta(text, text) from public;
grant execute on function public.mn_pedir_cuenta(text, text) to anon, authenticated;
