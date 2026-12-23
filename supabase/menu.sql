-- ============================================================================
--  MENÚ DIGITAL (carta QR) · mismo proyecto de Supabase que el catálogo y la agenda
--  Se ejecuta UNA vez en el SQL Editor (después de vigencia.sql, planes.sql, pagos.sql
--  y avisos.sql del catálogo). Se puede repetir sin problema.
--
--  Misma base que los otros productos:
--    · cada dueño tiene un negocio (mn_negocios) con slug, plan, nivel y activo_hasta
--    · prueba gratis de 30 días (una por usuario), luego se renueva pagando con Wompi
--    · durante la prueba todo funciona como Pro; luego según el nivel pagado
--    · el dueño no puede cambiarse plan, nivel ni fecha (solo saas_activar / pagos)
--
--  Planes del menú:
--    Esencial  hasta 80 platos · fotos · etiquetas · agotado · pedidos por WhatsApp
--              (para llevar) · carta imprimible con QR
--    Negocio   hasta 300 platos · opciones y adicionales · pedido en mesa (QR por mesa)
--              · domicilio con costo y pedido mínimo · categorías por horario
--              · estadísticas (visitas, pedidos y platos más pedidos)
--    Pro       platos ilimitados · promociones (precio especial y happy hour)
--              · carta en inglés · exportar pedidos a Excel (CSV)
-- ============================================================================

create table if not exists public.mn_negocios (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,60}$'),
  nombre text not null default '',
  descripcion text not null default '',
  ciudad text not null default '', direccion text not null default '', telefono text not null default '',
  whatsapp text not null default '', instagram text not null default '', horario text not null default '',
  wifi text not null default '',
  foto_url text not null default '', portada_url text not null default '',
  color_marca text not null default '', fuente text not null default 'moderna',
  acepta_llevar boolean not null default true,
  acepta_mesa boolean not null default false,
  acepta_domicilio boolean not null default false,
  mesas int not null default 0 check (mesas between 0 and 200),
  costo_domicilio bigint not null default 0 check (costo_domicilio >= 0),
  pedido_minimo bigint not null default 0 check (pedido_minimo >= 0),
  ingles boolean not null default false,
  nota_pedido text not null default '',
  publicado boolean not null default true,
  nivel text not null default 'esencial' check (nivel in ('esencial','negocio','pro')),
  plan text not null default 'prueba' check (plan in ('prueba','activo','pausado')),
  activo_hasta timestamptz not null default (now() + interval '30 days'),
  creado timestamptz not null default now()
);

create table if not exists public.mn_categorias (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references public.mn_negocios(id) on delete cascade,
  nombre text not null check (char_length(nombre) between 1 and 60),
  nombre_en text not null default '',
  desde time, hasta time,                 -- disponible solo en ese horario (Negocio+)
  activo boolean not null default true,
  orden int not null default 0,
  creado timestamptz not null default now()
);
create index if not exists mn_cat_neg on public.mn_categorias(negocio_id, orden);

create table if not exists public.mn_platos (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references public.mn_negocios(id) on delete cascade,
  categoria_id uuid references public.mn_categorias(id) on delete set null,
  nombre text not null check (char_length(nombre) between 1 and 80),
  nombre_en text not null default '',
  descripcion text not null default '' check (char_length(descripcion) <= 400),
  descripcion_en text not null default '' check (char_length(descripcion_en) <= 400),
  precio bigint not null default 0 check (precio >= 0),
  precio_promo bigint check (precio_promo is null or precio_promo >= 0),    -- Pro
  promo_desde time, promo_hasta time,                                        -- Pro: happy hour
  foto jsonb not null default '{}'::jsonb,                                   -- {g, t}
  etiquetas text[] not null default '{}',
  opciones jsonb not null default '[]'::jsonb,                               -- Negocio+
  agotado boolean not null default false,
  oculto boolean not null default false,
  orden int not null default 0,
  creado timestamptz not null default now()
);
create index if not exists mn_platos_neg on public.mn_platos(negocio_id, orden);

-- Pedidos: solo lo necesario para estadísticas (sin nombre, teléfono ni dirección del cliente)
create table if not exists public.mn_pedidos (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references public.mn_negocios(id) on delete cascade,
  tipo text not null check (tipo in ('llevar','mesa','domicilio')),
  mesa text not null default '',
  total bigint not null default 0,
  items jsonb not null default '[]'::jsonb,   -- [{id, nombre, cant, precio}]
  creado timestamptz not null default now()
);
create index if not exists mn_ped_neg on public.mn_pedidos(negocio_id, creado);

create table if not exists public.mn_visitas (
  negocio_id uuid not null references public.mn_negocios(id) on delete cascade,
  dia date not null, n int not null default 0,
  primary key (negocio_id, dia)
);

alter table public.mn_negocios enable row level security;
alter table public.mn_categorias enable row level security;
alter table public.mn_platos enable row level security;
alter table public.mn_pedidos enable row level security;
alter table public.mn_visitas enable row level security;

-- Nivel efectivo: en prueba vigente todo funciona como Pro
create or replace function public.mn_nivel_de(neg uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when n.plan = 'prueba' and n.activo_hasta > now() then 'pro' else n.nivel end from mn_negocios n where n.id = neg
$$;
revoke all on function public.mn_nivel_de(uuid) from public, anon;
grant execute on function public.mn_nivel_de(uuid) to authenticated;

-- ── Políticas ────────────────────────────────────────────────────────────────
drop policy if exists "mn_neg_pub" on public.mn_negocios;
create policy "mn_neg_pub" on public.mn_negocios for select using (publicado and public.saas_vigente(activo_hasta));
drop policy if exists "mn_neg_dueno" on public.mn_negocios;
create policy "mn_neg_dueno" on public.mn_negocios for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "mn_cat_pub" on public.mn_categorias;
create policy "mn_cat_pub" on public.mn_categorias for select using (
  activo and exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.publicado and public.saas_vigente(n.activo_hasta)));
drop policy if exists "mn_cat_dueno" on public.mn_categorias;
create policy "mn_cat_dueno" on public.mn_categorias for all to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()))
  with check (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));

drop policy if exists "mn_platos_pub" on public.mn_platos;
create policy "mn_platos_pub" on public.mn_platos for select using (
  not oculto and exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.publicado and public.saas_vigente(n.activo_hasta)));
drop policy if exists "mn_platos_dueno" on public.mn_platos;
create policy "mn_platos_dueno" on public.mn_platos for all to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()))
  with check (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));

drop policy if exists "mn_ped_dueno" on public.mn_pedidos;
create policy "mn_ped_dueno" on public.mn_pedidos for select to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));
drop policy if exists "mn_vis_dueno" on public.mn_visitas;
create policy "mn_vis_dueno" on public.mn_visitas for select to authenticated
  using (exists (select 1 from public.mn_negocios n where n.id = negocio_id and n.user_id = auth.uid()));

-- ── Guardas: prueba gratis, plan y nivel no los cambia el dueño ─────────────
drop trigger if exists saas_guard_menu on public.mn_negocios;
create trigger saas_guard_menu before insert or update on public.mn_negocios
  for each row execute function public.saas_vigencia_guard('menu');
drop trigger if exists mn_guard_nivel on public.mn_negocios;
create trigger mn_guard_nivel before insert or update on public.mn_negocios
  for each row execute function public.cat_nivel_guard();

-- Funciones por plan en el negocio (mesas/domicilio: Negocio+; inglés: Pro)
create or replace function public.mn_neg_plan() returns trigger language plpgsql security definer set search_path = public as $$
declare nv text;
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and tg_op = 'UPDATE' then
    nv := public.mn_nivel_de(new.id);
    if nv = 'esencial' then new.acepta_mesa := false; new.acepta_domicilio := false; new.mesas := 0; end if;
    if nv <> 'pro' then new.ingles := false; end if;
  end if;
  return new;
end $$;
revoke all on function public.mn_neg_plan() from public, anon, authenticated;
drop trigger if exists mn_guard_neg_plan on public.mn_negocios;
create trigger mn_guard_neg_plan before update on public.mn_negocios for each row execute function public.mn_neg_plan();

-- Platos: límite por plan y funciones según el nivel
create or replace function public.mn_plato_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare nv text; lim int; cnt int;
begin
  if coalesce(auth.role(), '') not in ('authenticated', 'anon') then return new; end if;
  nv := public.mn_nivel_de(new.negocio_id);
  if tg_op = 'INSERT' then
    lim := case nv when 'esencial' then 80 when 'negocio' then 300 else null end;
    if lim is not null then
      select count(*) into cnt from mn_platos where negocio_id = new.negocio_id;
      if cnt >= lim then raise exception 'Tu plan permite hasta % platos. Sube de plan para agregar más.', lim using errcode = 'P0001'; end if;
    end if;
  end if;
  if nv = 'esencial' then new.opciones := '[]'::jsonb; end if;
  if nv <> 'pro' then new.precio_promo := null; new.promo_desde := null; new.promo_hasta := null; new.nombre_en := ''; new.descripcion_en := ''; end if;
  if jsonb_typeof(new.opciones) <> 'array' or jsonb_array_length(new.opciones) > 8 then raise exception 'Máximo 8 grupos de opciones por plato.'; end if;
  if array_length(new.etiquetas, 1) > 6 then raise exception 'Máximo 6 etiquetas por plato.'; end if;
  return new;
end $$;
revoke all on function public.mn_plato_guard() from public, anon, authenticated;
drop trigger if exists mn_guard_plato on public.mn_platos;
create trigger mn_guard_plato before insert or update on public.mn_platos for each row execute function public.mn_plato_guard();

create or replace function public.mn_cat_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and public.mn_nivel_de(new.negocio_id) = 'esencial' then new.desde := null; new.hasta := null; end if;
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and public.mn_nivel_de(new.negocio_id) <> 'pro' then new.nombre_en := ''; end if;
  if (select count(*) from mn_categorias where negocio_id = new.negocio_id and id <> new.id) >= 40 then raise exception 'Máximo 40 categorías.'; end if;
  return new;
end $$;
revoke all on function public.mn_cat_guard() from public, anon, authenticated;
drop trigger if exists mn_guard_cat on public.mn_categorias;
create trigger mn_guard_cat before insert or update on public.mn_categorias for each row execute function public.mn_cat_guard();

-- ── Público: registrar visita y pedido (sin datos personales) ────────────────
create or replace function public.mn_visita(p_slug text) returns void
language plpgsql security definer set search_path = public as $$
declare nid uuid; hoy date;
begin
  select id into nid from mn_negocios where slug = p_slug and publicado and public.saas_vigente(activo_hasta);
  if nid is null then return; end if;
  hoy := (now() at time zone 'America/Bogota')::date;
  insert into mn_visitas (negocio_id, dia, n) values (nid, hoy, 1)
    on conflict (negocio_id, dia) do update set n = mn_visitas.n + 1;
end $$;
revoke all on function public.mn_visita(text) from public;
grant execute on function public.mn_visita(text) to anon, authenticated;

-- Recibe el carrito, recalcula el total con los precios de la base y lo guarda para estadísticas.
-- Devuelve el total verificado; el pedido en sí se envía por WhatsApp desde la página.
create or replace function public.mn_pedido(p_slug text, p_tipo text, p_mesa text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n mn_negocios; nv text; it jsonb; pl mn_platos; cant int; pu bigint; tot bigint := 0; lst jsonb := '[]'::jsonb; ex jsonb; extra bigint;
  ahora time;
begin
  select * into n from mn_negocios where slug = p_slug and publicado and public.saas_vigente(activo_hasta);
  if not found then raise exception 'Este menú no está disponible.'; end if;
  nv := public.mn_nivel_de(n.id);
  if p_tipo not in ('llevar','mesa','domicilio') then raise exception 'Tipo de pedido no válido.'; end if;
  if p_tipo = 'mesa' and (nv = 'esencial' or not n.acepta_mesa) then raise exception 'Este negocio no recibe pedidos en mesa.'; end if;
  if p_tipo = 'domicilio' and (nv = 'esencial' or not n.acepta_domicilio) then raise exception 'Este negocio no hace domicilios.'; end if;
  if p_tipo = 'llevar' and not n.acepta_llevar then raise exception 'Este negocio no recibe pedidos para llevar.'; end if;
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
    extra := 0;
    if nv <> 'esencial' and jsonb_typeof(it->'ops') = 'array' then
      for ex in select * from jsonb_array_elements(it->'ops') loop
        extra := extra + coalesce((select (o->>'p')::bigint from jsonb_array_elements(pl.opciones) g, jsonb_array_elements(g->'items') o
                                   where g->>'nombre' = ex->>'g' and o->>'n' = ex->>'n' limit 1), 0);
      end loop;
    end if;
    tot := tot + (pu + extra) * cant;
    lst := lst || jsonb_build_object('id', pl.id, 'nombre', pl.nombre, 'cant', cant, 'precio', pu + extra);
  end loop;
  if p_tipo = 'domicilio' then
    if tot < n.pedido_minimo then raise exception 'El pedido mínimo para domicilio es de $%.', to_char(n.pedido_minimo, 'FM999G999G999'); end if;
    tot := tot + n.costo_domicilio;
  end if;
  insert into mn_pedidos (negocio_id, tipo, mesa, total, items) values (n.id, p_tipo, left(coalesce(p_mesa, ''), 10), tot, lst);
  return jsonb_build_object('total', tot, 'items', lst, 'domicilio', case when p_tipo = 'domicilio' then n.costo_domicilio else 0 end);
end $$;
revoke all on function public.mn_pedido(text, text, text, jsonb) from public;
grant execute on function public.mn_pedido(text, text, text, jsonb) to anon, authenticated;

-- ── Estadísticas para el dueño (Negocio y Pro) ───────────────────────────────
create or replace function public.mn_estadisticas(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare nid uuid; nv text; r jsonb;
begin
  select id into nid from mn_negocios where user_id = auth.uid();
  if nid is null then raise exception 'Sin negocio.'; end if;
  nv := public.mn_nivel_de(nid);
  if nv = 'esencial' then raise exception 'Las estadísticas están disponibles desde el plan Negocio.'; end if;
  select jsonb_build_object(
    'nivel', nv,
    'visitas', coalesce((select sum(n) from mn_visitas where negocio_id = nid and dia between p_desde and p_hasta), 0),
    'pedidos', (select count(*) from mn_pedidos where negocio_id = nid and (creado at time zone 'America/Bogota')::date between p_desde and p_hasta),
    'total', coalesce((select sum(total) from mn_pedidos where negocio_id = nid and (creado at time zone 'America/Bogota')::date between p_desde and p_hasta), 0),
    'por_tipo', coalesce((select jsonb_object_agg(tipo, c) from (select tipo, count(*) c from mn_pedidos where negocio_id = nid and (creado at time zone 'America/Bogota')::date between p_desde and p_hasta group by tipo) t), '{}'::jsonb),
    'top', coalesce((select jsonb_agg(x order by x->>'cant' desc) from (
        select jsonb_build_object('nombre', i->>'nombre', 'cant', sum((i->>'cant')::int), 'valor', sum((i->>'cant')::int * (i->>'precio')::bigint)) x
        from mn_pedidos p, jsonb_array_elements(p.items) i
        where p.negocio_id = nid and (p.creado at time zone 'America/Bogota')::date between p_desde and p_hasta
        group by i->>'nombre' order by sum((i->>'cant')::int) desc limit 10) t), '[]'::jsonb),
    'por_dia', coalesce((select jsonb_agg(jsonb_build_object('dia', d, 'visitas', v, 'pedidos', pe) order by d) from (
        select g::date d,
          coalesce((select n from mn_visitas where negocio_id = nid and dia = g::date), 0) v,
          (select count(*) from mn_pedidos where negocio_id = nid and (creado at time zone 'America/Bogota')::date = g::date) pe
        from generate_series(p_desde, p_hasta, interval '1 day') g) t), '[]'::jsonb)
  ) into r;
  return r;
end $$;
revoke all on function public.mn_estadisticas(date, date) from public, anon;
grant execute on function public.mn_estadisticas(date, date) to authenticated;

-- Pedidos detallados para exportar (Pro)
create or replace function public.mn_pedidos_csv(p_desde date, p_hasta date) returns setof public.mn_pedidos
language plpgsql stable security definer set search_path = public as $$
declare nid uuid;
begin
  select id into nid from mn_negocios where user_id = auth.uid();
  if nid is null then raise exception 'Sin negocio.'; end if;
  if public.mn_nivel_de(nid) <> 'pro' then raise exception 'Exportar pedidos está disponible en el plan Pro.'; end if;
  return query select * from mn_pedidos where negocio_id = nid and (creado at time zone 'America/Bogota')::date between p_desde and p_hasta order by creado desc;
end $$;
revoke all on function public.mn_pedidos_csv(date, date) from public, anon;
grant execute on function public.mn_pedidos_csv(date, date) to authenticated;

-- ── Fotos: mismo bucket "fotos"; el dueño del menú escribe en la carpeta de su negocio ──
drop policy if exists "fotos_menu_subir" on storage.objects;
create policy "fotos_menu_subir" on storage.objects for insert to authenticated with check (
  bucket_id = 'fotos' and (storage.foldername(name))[1] in (select id::text from public.mn_negocios where user_id = auth.uid()));
drop policy if exists "fotos_menu_editar" on storage.objects;
create policy "fotos_menu_editar" on storage.objects for update to authenticated using (
  bucket_id = 'fotos' and (storage.foldername(name))[1] in (select id::text from public.mn_negocios where user_id = auth.uid()));
drop policy if exists "fotos_menu_borrar" on storage.objects;
create policy "fotos_menu_borrar" on storage.objects for delete to authenticated using (
  bucket_id = 'fotos' and (storage.foldername(name))[1] in (select id::text from public.mn_negocios where user_id = auth.uid()));

-- ── Funciones compartidas: ahora sirven a catálogo, agenda Y menú ────────────
create or replace function public.saas_nivel(p_producto text, p_slug text, p_nivel text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if p_nivel not in ('esencial','negocio','pro') then raise exception 'nivel: esencial, negocio o pro'; end if;
  if p_producto = 'catalogo' then update negocios set nivel = p_nivel where slug = p_slug;
  elsif p_producto = 'agenda' then update ag_negocios set nivel = p_nivel where slug = p_slug;
  elsif p_producto = 'menu' then update mn_negocios set nivel = p_nivel where slug = p_slug;
  else raise exception 'producto: catalogo, agenda o menu'; end if;
  if not found then raise exception 'No existe ese negocio (%).', p_slug; end if;
  return p_nivel;
end $$;
revoke all on function public.saas_nivel(text, text, text) from public, anon, authenticated;

create or replace function public.saas_activar(p_producto text, p_slug text, p_dias int default 30, p_nivel text default null)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare nueva timestamptz;
begin
  if p_nivel is not null and p_nivel not in ('esencial','negocio','pro') then raise exception 'nivel: esencial, negocio o pro'; end if;
  if p_producto = 'catalogo' then
    update negocios set plan = 'activo', activo_hasta = greatest(now(), activo_hasta) + make_interval(days => p_dias),
      nivel = coalesce(p_nivel, nivel) where slug = p_slug returning activo_hasta into nueva;
  elsif p_producto = 'agenda' then
    update ag_negocios set plan = 'activo', activo_hasta = greatest(now(), activo_hasta) + make_interval(days => p_dias),
      nivel = coalesce(p_nivel, nivel) where slug = p_slug returning activo_hasta into nueva;
  elsif p_producto = 'menu' then
    update mn_negocios set plan = 'activo', activo_hasta = greatest(now(), activo_hasta) + make_interval(days => p_dias),
      nivel = coalesce(p_nivel, nivel) where slug = p_slug returning activo_hasta into nueva;
  else raise exception 'producto: catalogo, agenda o menu'; end if;
  if nueva is null then raise exception 'No existe ese negocio (%).', p_slug; end if;
  return nueva;
end $$;
revoke all on function public.saas_activar(text, text, int, text) from public, anon, authenticated;

drop function if exists public.saas_resumen();
create or replace function public.saas_resumen()
returns table (producto text, slug text, nombre text, plan text, nivel text, activo_hasta timestamptz, dias_restantes int, correo text)
language sql security definer set search_path = public as $$
  select 'catalogo', n.slug, n.nombre, n.plan, n.nivel, n.activo_hasta, ceil(extract(epoch from n.activo_hasta - now()) / 86400)::int, u.email::text
    from negocios n left join auth.users u on u.id = n.user_id
  union all
  select 'agenda', n.slug, n.nombre, n.plan, n.nivel, n.activo_hasta, ceil(extract(epoch from n.activo_hasta - now()) / 86400)::int, u.email::text
    from ag_negocios n left join auth.users u on u.id = n.user_id
  union all
  select 'menu', n.slug, n.nombre, n.plan, n.nivel, n.activo_hasta, ceil(extract(epoch from n.activo_hasta - now()) / 86400)::int, u.email::text
    from mn_negocios n left join auth.users u on u.id = n.user_id
  order by 6
$$;
revoke all on function public.saas_resumen() from public, anon, authenticated;

grant select on public.mn_negocios to service_role;

-- ── Avisos de vencimiento: ahora incluyen el menú ───────────────────────────
create or replace function public.saas_enviar_avisos() returns int
language plpgsql security definer set search_path = public, extensions, vault as $$
declare
  k text; rem text; cop text; wa text; precio text;
  r record; d int; t text; asunto text; msg text; cuerpo text; enlace text; panel text; n int := 0; filas int; para text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_key' limit 1;
  if k is null or k = '' then return 0; end if;
  select valor into rem from saas_ajustes where clave = 'remitente';
  select valor into cop from saas_ajustes where clave = 'copia';
  select valor into wa from saas_ajustes where clave = 'contacto_wa';
  select valor into precio from saas_ajustes where clave = 'precio';

  for r in
    select n1.user_id, 'catálogo de vehículos'::text as prod, 'catalogo'::text as p, n1.nombre, n1.activo_hasta, n1.plan from negocios n1
    union all
    select n2.user_id, 'agenda de citas', 'agenda', n2.nombre, n2.activo_hasta, n2.plan from ag_negocios n2
    union all
    select n3.user_id, 'menú digital', 'menu', n3.nombre, n3.activo_hasta, n3.plan from mn_negocios n3
  loop
    continue when r.plan = 'pausado';
    d := ceil(extract(epoch from (r.activo_hasta - now())) / 86400)::int;
    t := case d when 7 then 'd7' when 2 then 'd2' when 0 then 'd0' when -3 then 'pausa' else null end;
    continue when t is null;

    select u.email into para from auth.users u where u.id = r.user_id;
    continue when para is null;
    insert into saas_avisos (user_id, producto, tipo, ciclo) values (r.user_id, r.p, t, r.activo_hasta::date) on conflict do nothing;
    get diagnostics filas = row_count;
    continue when filas = 0;

    panel := case r.p when 'agenda' then 'https://3v4n5.github.io/agenda-saas/panel.html' when 'menu' then 'https://3v4n5.github.io/menu-saas/panel.html' else 'https://3v4n5.github.io/catalogo-saas/panel.html' end;
    enlace := 'https://wa.me/' || coalesce(nullif(wa, ''), '573236803369') || '?text=' ||
              replace('Hola, tengo una duda con mi ' || r.prod || ' (' || coalesce(r.nombre, '') || ')', ' ', '%20');
    if t = 'd7' then
      asunto := 'Tu ' || r.prod || ' vence en 7 días';
      msg := 'Tu ' || r.prod || ' <b>' || saas_html(r.nombre) || '</b> vence el ' || to_char(r.activo_hasta at time zone 'America/Bogota', 'DD/MM/YYYY') || '. Para que siga funcionando sin interrupciones, paga tu plan desde el panel.';
    elsif t = 'd2' then
      asunto := 'Quedan 2 días de tu ' || r.prod;
      msg := 'En 2 días vence tu ' || r.prod || ' <b>' || saas_html(r.nombre) || '</b>. Al vencer, tu página pública se pausa y tus clientes dejan de verla. Paga hoy y no se interrumpe.';
    elsif t = 'd0' then
      asunto := 'Tu ' || r.prod || ' venció hoy';
      msg := 'Tu ' || r.prod || ' <b>' || saas_html(r.nombre) || '</b> venció. Tienes 3 días de gracia: pasado ese plazo la página pública se pausa. Tu información está segura y vuelve a aparecer apenas pagues.';
    else
      asunto := 'Tu ' || r.prod || ' está en pausa';
      msg := 'Tu página <b>' || saas_html(r.nombre) || '</b> está en pausa por vencimiento. No perdiste nada: tus datos están guardados y todo se reactiva apenas pagues tu plan.';
    end if;
    cuerpo := saas_aviso_html(asunto, msg, panel, enlace, precio);

    perform net.http_post(
      url := 'https://api.resend.com/emails',
      headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
      body := jsonb_build_object('from', coalesce(nullif(rem, ''), 'Devans <no-responder@devans.online>'), 'to', jsonb_build_array(para), 'subject', asunto, 'html', cuerpo)
              || case when coalesce(cop, '') <> '' then jsonb_build_object('bcc', jsonb_build_array(cop)) else '{}'::jsonb end);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.saas_enviar_avisos() from public, anon, authenticated;

-- ── Permisos de las tablas (las políticas RLS de arriba deciden qué fila ve cada quien) ──
grant select on public.mn_negocios, public.mn_categorias, public.mn_platos to anon;
grant select, insert, update, delete on public.mn_negocios, public.mn_categorias, public.mn_platos to authenticated;
grant select on public.mn_pedidos, public.mn_visitas to authenticated;
grant all on public.mn_negocios, public.mn_categorias, public.mn_platos, public.mn_pedidos, public.mn_visitas to service_role;
