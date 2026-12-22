/* Capa de datos del menú digital. Dos motores con la misma interfaz:
   · demo      → localStorage (sin servidor, para probar)
   · supabase  → PostgREST + Auth + Storage por fetch (sin librerías)
   Misma base que el catálogo y la agenda de Devans.                            */
(() => {
  const C = window.CFG || {};
  const Q = new URLSearchParams(location.search);
  /* ?demo=1 abre la demostración; la página pública sin ?n=slug también muestra el ejemplo */
  const FD = Q.has('demo') || (document.currentScript && document.currentScript.dataset.publico === '1' && !Q.get('n'));
  const SB = !!(C.supabaseUrl && C.supabaseKey) && !FD;
  const base = (C.supabaseUrl || '').replace(/\/$/, '');
  const uid = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2));
  const slugify = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40) || 'negocio';
  const LIMP = { esencial: 80, negocio: 300, pro: Infinity };
  const nivelDe = n => !n ? 'esencial' : (n.plan === 'prueba' && new Date(n.activo_hasta) > Date.now()) ? 'pro' : (n.nivel || 'esencial');
  const hhmm = () => { const d = new Date(new Date().toLocaleString('en-US', { timeZone: 'America/Bogota' })); return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0'); };
  const t5 = t => t ? String(t).slice(0, 5) : '';
  const enFranja = (d, h, ahora = hhmm()) => { d = t5(d); h = t5(h); if (!d || !h) return true; return d <= h ? (ahora >= d && ahora <= h) : (ahora >= d || ahora <= h); };
  /* Precio que aplica ahora (promo de Pro, con happy hour opcional) */
  const precioAhora = (p, nv) => (nv === 'pro' && p.precio_promo != null && p.precio_promo !== '' && enFranja(p.promo_desde, p.promo_hasta)) ? Number(p.precio_promo) : Number(p.precio || 0);
  const extraOps = (p, ops, nv) => nv === 'esencial' ? 0 : (ops || []).reduce((t, o) => { const g = (p.opciones || []).find(x => x.nombre === o.g); const it = g && (g.items || []).find(x => x.n === o.n); return t + (it ? Number(it.p) || 0 : 0); }, 0);

  /* ─────────── imágenes: redimensiona en el navegador ─────────── */
  /* ─────────── imágenes: redimensiona en el navegador ─────────── */
  async function procesar(file, max, q) {
    const bmp = await createImageBitmap(file, { imageOrientation: 'from-image' });
    const k = Math.min(1, max / Math.max(bmp.width, bmp.height));
    const w = Math.round(bmp.width * k), h = Math.round(bmp.height * k);
    const cv = document.createElement('canvas'); cv.width = w; cv.height = h;
    cv.getContext('2d').drawImage(bmp, 0, 0, w, h); bmp.close && bmp.close();
    let blob = await new Promise(r => cv.toBlob(r, 'image/webp', q));
    if (!blob || blob.type !== 'image/webp') blob = await new Promise(r => cv.toBlob(r, 'image/jpeg', q));
    return blob; // sin EXIF: el canvas no conserva metadatos (ni GPS)
  }
  const aDataUrl = b => new Promise(r => { const f = new FileReader(); f.onload = () => r(f.result); f.readAsDataURL(b); });
  const ext = b => b.type === 'image/webp' ? 'webp' : 'jpg';

  /* ─────────── MODO DEMO ─────────── */
  const KD = 'menu-demo-v3';
  const dd = n => { const x = new Date(Date.now() - n * 864e5); return x.toISOString().slice(0, 10); };
  const semilla = () => {
    const c = [['c1', 'Desayunos', 'Breakfast', '06:00', '11:00'], ['c2', 'Almuerzo del día', "Today's lunch", '11:00', '15:30'], ['c3', 'Platos fuertes', 'Main dishes'], ['c4', 'Bebidas', 'Drinks'], ['c5', 'Postres', 'Desserts']]
      .map(([id, nombre, nombre_en, desde, hasta], i) => ({ id, nombre, nombre_en, desde: desde || null, hasta: hasta || null, activo: true, orden: i }));
    const BEB = [{ nombre: 'Bebida', min: 0, max: 1, items: [{ n: 'Limonada natural', p: 4000 }, { n: 'Jugo de lulo', p: 5000 }, { n: 'Gaseosa', p: 3500 }] }];
    const P = [
      ['c1', 'Calentado valluno', 'Valle-style breakfast', 'Fríjoles, arroz, huevo, arepa y chocolate.', 'Beans, rice, egg, arepa and hot chocolate.', 16000, ['popular'], [], 'photo-1525351484163-7529414344d8'],
      ['c1', 'Pandebono con chocolate', 'Pandebono & hot chocolate', 'Tres pandebonos recién horneados.', 'Three freshly baked cheese breads.', 9000, ['nuevo'], [], 'photo-1509440159596-0249088772ff'],
      ['c2', 'Menú del día: sancocho de gallina', "Today's set: hen sancocho", 'Sopa, seco con arroz, ensalada, maduro y jugo.', 'Soup, main with rice, salad, plantain and juice.', 18000, ['chef'], [], 'photo-1547592180-85f173990554'],
      ['c3', 'Bandeja paisa', 'Bandeja paisa', 'Fríjoles, chicharrón, carne molida, chorizo, huevo, arroz, aguacate y arepa.', 'Beans, pork belly, ground beef, chorizo, egg, rice, avocado and arepa.', 32000, ['popular'], BEB.concat([{ nombre: 'Término del huevo', min: 1, max: 1, items: [{ n: 'Frito', p: 0 }, { n: 'Pericos', p: 0 }] }]), 'photo-1604908176997-125f25cc6f3d'],
      ['c3', 'Churrasco 300 g', 'Churrasco steak 300 g', 'Con papa criolla, chimichurri y ensalada.', 'With yellow potatoes, chimichurri and salad.', 42000, [], [{ nombre: 'Término', min: 1, max: 1, items: [{ n: '3/4', p: 0 }, { n: 'Bien asado', p: 0 }, { n: 'Medio', p: 0 }] }, { nombre: 'Adicionales', min: 0, max: 3, items: [{ n: 'Huevo', p: 2500 }, { n: 'Aguacate', p: 4000 }, { n: 'Queso', p: 3000 }] }], 'photo-1558030006-450675393462'],
      ['c3', 'Bowl vegetariano', 'Veggie bowl', 'Quinoa, garbanzos, aguacate y vegetales asados.', 'Quinoa, chickpeas, avocado and roasted vegetables.', 26000, ['vegetariano', 'singluten'], [], 'photo-1512621776951-a57141f2eefd'],
      ['c3', 'Picada para dos', 'Platter for two', 'Chicharrón, chorizo, morcilla, papa y arepa.', 'Pork belly, chorizo, blood sausage, potato and arepa.', 48000, ['picante'], [], 'photo-1544025162-d76694265947', true],
      ['c4', 'Limonada de coco', 'Coconut lemonade', '', '', 9000, ['popular'], [], 'photo-1556679343-c7306c1976bc', false, 7000, '17:00', '19:00'],
      ['c4', 'Cerveza nacional', 'Local beer', '', '', 7000, [], [], 'photo-1608270586620-248524c67de9', false, 5000, '17:00', '19:00'],
      ['c5', 'Postre de natas', 'Natas dessert', 'Receta de la abuela.', "Grandma's recipe.", 8000, [], [], 'photo-1551024601-bec78aea704b'],
    ].map(([cat, nombre, nombre_en, descripcion, descripcion_en, precio, etiquetas, opciones, foto, agotado, promo, pd, ph], i) => ({
      id: 'p' + i, categoria_id: cat, nombre, nombre_en, descripcion, descripcion_en, precio, etiquetas, opciones, agotado: !!agotado, oculto: false, orden: i,
      precio_promo: promo || null, promo_desde: pd || null, promo_hasta: ph || null,
      foto: { g: 'https://images.unsplash.com/' + foto + '?w=900&q=70&auto=format&fit=crop', t: 'https://images.unsplash.com/' + foto + '?w=420&q=65&auto=format&fit=crop' } }));
    const ped = []; for (let i = 0; i < 40; i++) { const p = P[(i * 7) % P.length]; const cant = 1 + (i % 3); ped.push({ id: 'o' + i, tipo: ['mesa', 'llevar', 'domicilio'][i % 3], mesa: i % 3 === 0 ? String(1 + i % 8) : '', total: p.precio * cant, items: [{ id: p.id, nombre: p.nombre, cant, precio: p.precio, ops: [], nota: '' }], creado: dd(i % 14 + 1) + 'T13:00:00', estado: 'entregado', pagado: true, numero: 1 + i % 20, codigo: 'h' + i, metodo: 'efectivo', nombre: '', nota: '', cuenta_id: null }); }
    const hace = m => new Date(Date.now() - m * 6e4).toISOString(), it = (i, cant, nota, ops) => ({ id: P[i].id, nombre: P[i].nombre, cant, precio: P[i].precio + (ops ? 5000 : 0), ops: ops || [], nota: nota || '' });
    const act = [['por_cobrar', 'llevar', '', [it(3, 1, 'Sin chicharrón')], 'Camila', 'nequi', 2], ['nuevo', 'llevar', '', [it(5, 1), it(7, 2)], 'Jorge', 'efectivo', 5], ['preparando', 'mesa', '5', [it(3, 2, '', [{ g: 'Bebida', n: 'Jugo de lulo' }]), it(8, 2)], 'Mesa 5', '', 9, 'cta5'], ['listo', 'domicilio', '', [it(4, 1)], 'Andrés', 'datafono', 14]];
    act.forEach(([estado, tipo, mesa, items, nombre, metodo, min, cta], i) => ped.unshift({ id: 'a' + i, tipo, mesa, items, total: items.reduce((t, x) => t + x.precio * x.cant, 0) + (tipo === 'domicilio' ? 5000 : 0), creado: hace(min), estado, pagado: estado !== 'por_cobrar' && tipo !== 'mesa', numero: 21 + (3 - i), codigo: 'demo' + i, metodo, nombre, telefono: tipo === 'domicilio' ? '300 000 0000' : '', direccion: tipo === 'domicilio' ? 'Cra. 4 # 8-15, San Antonio' : '', nota: '', cuenta_id: cta || null }));
    const cuentas = [{ id: 'cta5', mesa: '5', abierta: true, pide_cuenta: false, pagada: false, metodo: '', creado: hace(9) }];
    const vis = {}; for (let i = 0; i < 14; i++) vis[dd(i)] = 30 + ((i * 17) % 40);
    return {
      sesion: false, nivel: 'pro', categorias: c, platos: P, pedidos: ped, visitas: vis, cuentas,
      negocio: { id: 'n1', slug: C.slug || 'demo', nombre: 'La Fonda de Cali', descripcion: 'Comida típica vallecaucana desde 1998.', ciudad: 'Cali', direccion: 'Cra. 5 # 10-20, San Antonio', telefono: '602 000 0000', whatsapp: '573000000000', instagram: '', horario: 'Lun a dom · 7 am a 9 pm', wifi: 'LaFonda2024', foto_url: '', portada_url: 'https://images.unsplash.com/photo-1517248135467-4c7edcad34c4?w=1400&q=70&auto=format&fit=crop', color_marca: '#b45309', fuente: 'elegante',
        acepta_llevar: true, acepta_mesa: true, acepta_domicilio: true, mesas: 12, costo_domicilio: 5000, pedido_minimo: 25000, ingles: true, nota_pedido: '', modo_pedido: 'ticket', pago_momento: 'antes', pago_en_linea: true, metodos: ['efectivo', 'datafono', 'nequi'], pago_info: 'Nequi 300 000 0000 a nombre de La Fonda', prefijo: 'A', publicado: true, nivel: 'pro', plan: 'prueba', activo_hasta: new Date(Date.now() + 12 * 864e5).toISOString(), ejemplo: true },
    };
  };
  const leerD = () => { try { return JSON.parse(localStorage.getItem(KD)) || semilla(); } catch { return semilla(); } };
  const guardarD = d => { try { localStorage.setItem(KD, JSON.stringify(d)); } catch (e) { throw new Error('El navegador se quedó sin espacio de prueba. Borra fotos o usa la versión real para guardar de verdad.'); } };
  const nvD = d => d.nivel || 'pro';
  const limpiarPlato = (x, nv) => { if (nv === 'esencial') x.opciones = []; if (nv !== 'pro') { x.precio_promo = null; x.promo_desde = null; x.promo_hasta = null; x.nombre_en = ''; x.descripcion_en = ''; } return x; };
  const calcEst = (ped, vis, desde, hasta, nv) => {
    if (nv === 'esencial') throw new Error('Las estadísticas están disponibles desde el plan Negocio.');
    const P = ped.filter(p => { if (p.estado === 'cancelado') return false; const d = String(p.creado).slice(0, 10); return d >= desde && d <= hasta; });
    const top = {}, tipo = {}; P.forEach(p => { tipo[p.tipo] = (tipo[p.tipo] || 0) + 1; p.items.forEach(i => { const k = i.nombre; top[k] = top[k] || { nombre: k, cant: 0, valor: 0 }; top[k].cant += i.cant; top[k].valor += i.cant * i.precio; }); });
    const dias = []; for (let d = new Date(desde + 'T12:00:00'); d.toISOString().slice(0, 10) <= hasta; d.setDate(d.getDate() + 1)) { const k = d.toISOString().slice(0, 10); dias.push({ dia: k, visitas: vis[k] || 0, pedidos: P.filter(p => String(p.creado).slice(0, 10) === k).length }); }
    return { nivel: nv, visitas: dias.reduce((t, x) => t + x.visitas, 0), pedidos: P.length, total: P.reduce((t, p) => t + p.total, 0), por_tipo: tipo, top: Object.values(top).sort((a, b) => b.cant - a.cant).slice(0, 10), por_dia: dias };
  };

  const demo = {
    modo: 'demo',
    async publico() { const d = leerD(); return { negocio: { ...d.negocio, nivel_efectivo: nvD(d) }, categorias: d.categorias.filter(c => c.activo).sort((a, b) => a.orden - b.orden), platos: d.platos.filter(p => !p.oculto).sort((a, b) => a.orden - b.orden) }; },
    async visita() { const d = leerD(), k = dd(0); d.visitas[k] = (d.visitas[k] || 0) + 1; guardarD(d); },
    async pedido(slug, tipo, mesa, items, cli) {
      const d = leerD(), nv = nvD(d), n = d.negocio; cli = cli || {}; let total = 0; const lst = [];
      for (const it of items) { const p = d.platos.find(x => x.id === it.id && !x.oculto && !x.agotado); if (!p) throw new Error('Un plato de tu pedido ya no está disponible. Revisa el carrito.'); const pu = precioAhora(p, nv) + extraOps(p, it.ops, nv); total += pu * it.cant; lst.push({ id: p.id, nombre: p.nombre, cant: it.cant, precio: pu, ops: nv === 'esencial' ? [] : (it.ops || []), nota: it.nota || '' }); }
      if (tipo === 'domicilio') { if (total < n.pedido_minimo) throw new Error('El pedido mínimo para domicilio es de $' + Number(n.pedido_minimo).toLocaleString('es-CO') + '.'); total += n.costo_domicilio; }
      const dom = tipo === 'domicilio' ? n.costo_domicilio : 0;
      if (!(n.modo_pedido === 'ticket' && nv !== 'esencial')) { d.pedidos.unshift({ id: uid(), tipo, mesa: mesa || '', total, items: lst, creado: new Date().toISOString(), estado: 'whatsapp' }); guardarD(d); return { total, items: lst, domicilio: dom }; }
      if (!String(cli.nombre || '').trim()) throw new Error('Escribe tu nombre para llamarte cuando esté listo.');
      if (tipo === 'domicilio' && (!String(cli.direccion || '').trim() || !String(cli.telefono || '').trim())) throw new Error('Para domicilio necesitamos dirección y teléfono.');
      const hoyK = new Date().toDateString(), numero = Math.max(0, ...d.pedidos.filter(p => p.numero && new Date(p.creado).toDateString() === hoyK).map(p => p.numero)) + 1;
      let cuenta_id = null; if (tipo === 'mesa') { let c = d.cuentas.find(x => x.mesa === String(mesa) && x.abierta && !x.pagada); if (!c) { c = { id: uid(), mesa: String(mesa), abierta: true, pide_cuenta: false, pagada: false, metodo: '', creado: new Date().toISOString() }; d.cuentas.push(c); } cuenta_id = c.id; }
      const estado = tipo === 'mesa' ? 'nuevo' : n.pago_momento === 'antes' ? 'por_cobrar' : 'nuevo', codigo = uid().replace(/-/g, '').slice(0, 16);
      d.pedidos.unshift({ id: uid(), tipo, mesa: mesa || '', total, items: lst, creado: new Date().toISOString(), actualizado: new Date().toISOString(), estado, pagado: false, numero, codigo, metodo: (n.metodos || []).includes(cli.metodo) || (cli.metodo === 'en_linea' && n.pago_en_linea && nv === 'pro') ? cli.metodo : '', nombre: String(cli.nombre).trim().slice(0, 40), telefono: tipo === 'domicilio' ? cli.telefono : '', direccion: tipo === 'domicilio' ? cli.direccion : '', nota: cli.nota || '', cuenta_id });
      guardarD(d); return { total, items: lst, domicilio: dom, codigo, numero, ticket: (n.prefijo || 'A') + '-' + String(numero).padStart(3, '0'), estado };
    },
    async ticket(codigo) {
      const d = leerD(), n = d.negocio, p = d.pedidos.find(x => x.codigo === codigo); if (!p) return null;
      const tk = x => (n.prefijo || 'A') + '-' + String(x.numero).padStart(3, '0');
      const r = { negocio: { nombre: n.nombre, slug: n.slug, foto_url: n.foto_url, color_marca: n.color_marca, fuente: n.fuente, whatsapp: n.whatsapp, pago_info: n.pago_info, metodos: n.metodos, pago_momento: n.pago_momento, en_linea: !!n.pago_en_linea && nvD(d) === 'pro' },
        pedido: { ticket: tk(p), estado: p.estado, tipo: p.tipo, mesa: p.mesa, total: p.total, items: p.items, pagado: p.pagado, metodo: p.metodo, nombre: String(p.nombre || '').split(' ')[0], creado: p.creado, actualizado: p.actualizado,
          antes: d.pedidos.filter(q => ['nuevo', 'preparando'].includes(q.estado) && q.creado < p.creado).length } };
      if (p.cuenta_id) { const c = d.cuentas.find(x => x.id === p.cuenta_id), qs = d.pedidos.filter(q => q.cuenta_id === c.id && q.estado !== 'cancelado').sort((a, b) => a.creado < b.creado ? -1 : 1);
        r.cuenta = { mesa: c.mesa, abierta: c.abierta, pide_cuenta: c.pide_cuenta, pagada: !!c.pagada, metodo: c.metodo, total: qs.reduce((t, q) => t + q.total, 0), pedidos: qs.map(q => ({ ticket: tk(q), estado: q.estado, total: q.total, items: q.items, creado: q.creado })) }; }
      return r;
    },
    async pedirCuenta(codigo, metodo) { const d = leerD(), p = d.pedidos.find(x => x.codigo === codigo), c = p && d.cuentas.find(x => x.id === p.cuenta_id && x.abierta); if (!c) throw new Error('Este pedido no tiene una cuenta de mesa abierta.'); c.pide_cuenta = true; c.metodo = (d.negocio.metodos || []).includes(metodo) || metodo === 'en_linea' ? metodo : ''; guardarD(d); return true; },
    async pagarEnLinea(codigo, cuenta) {
      const d = leerD(), p = d.pedidos.find(x => x.codigo === codigo); if (!p) throw new Error('No encontramos este pedido.');
      if (p.cuenta_id && (cuenta || p.tipo === 'mesa')) { d.pedidos.forEach(q => { if (q.cuenta_id === p.cuenta_id && q.estado !== 'cancelado') { q.pagado = true; q.metodo = 'en_linea'; } }); const c = d.cuentas.find(x => x.id === p.cuenta_id); c.pagada = true; c.pide_cuenta = true; c.metodo = 'en_linea'; }
      else { p.pagado = true; p.metodo = 'en_linea'; if (p.estado === 'por_cobrar') p.estado = 'nuevo'; }
      guardarD(d); return { demo: true };
    },
    async verificarPago() { return { ok: true }; },
    async wompiEstado() { const d = leerD(); return d.wompi ? { conectado: true, activo: true, modo: 'pruebas', publica: d.wompi, integridad: '••••demo' } : { conectado: !!d.negocio.pago_en_linea, activo: !!d.negocio.pago_en_linea, modo: 'pruebas', publica: 'pub_test_demo', integridad: '••••demo' }; },
    async wompiGuardar(pub) { const d = leerD(); if (!/^pub_(test|prod)_/.test(pub || '')) throw new Error('La llave pública debe empezar por pub_prod_ (o pub_test_ para pruebas).'); d.wompi = pub; d.negocio.pago_en_linea = true; guardarD(d); return demo.wompiEstado(); },
    async wompiQuitar() { const d = leerD(); d.wompi = null; d.negocio.pago_en_linea = false; guardarD(d); return true; },
    async ordenes() { const d = leerD(), lim = Date.now() - 18 * 36e5; return { pedidos: d.pedidos.filter(p => p.estado !== 'whatsapp' && p.numero && new Date(p.creado) > lim).sort((a, b) => a.creado < b.creado ? -1 : 1), cuentas: d.cuentas.filter(c => c.abierta) }; },
    async actualizarOrden(id, cambios) { const d = leerD(), p = d.pedidos.find(x => x.id === id); if (!p) return; if (cambios.estado === 'nuevo' && p.estado === 'por_cobrar') p.pagado = true; Object.assign(p, cambios, { actualizado: new Date().toISOString() }); guardarD(d); },
    async cerrarCuenta(id) { const d = leerD(); d.pedidos.forEach(p => { if (p.cuenta_id === id) { p.pagado = true; if (p.estado !== 'cancelado') p.estado = 'entregado'; } }); const c = d.cuentas.find(x => x.id === id); if (c) c.abierta = false; guardarD(d); },
    async sesion() { return leerD().sesion ? { email: 'demo@menu.local' } : null; },
    async entrar() { const d = leerD(); d.sesion = true; guardarD(d); return { email: 'demo@menu.local' }; },
    async registrar(e, p) { return demo.entrar(e, p); },
    async recuperar() { throw new Error('En el demo no hay recuperación de contraseña.'); },
    async salir() { const d = leerD(); d.sesion = false; guardarD(d); },
    async miNegocio() { const d = leerD(); return { ...d.negocio, nivel: nvD(d), plan: 'demo' }; },
    async guardarNegocio(n) { const d = leerD(); d.negocio = { ...d.negocio, ...n }; guardarD(d); return d.negocio; },
    async borrarNegocio() { const d = semilla(); d.platos = []; d.categorias = []; d.pedidos = []; d.visitas = {}; d.negocio = { ...d.negocio, nombre: '', whatsapp: '', ejemplo: false }; d.sesion = false; guardarD(d); },
    async nivel() { return nvD(leerD()); },
    async cambiarNivelDemo(n) { const d = leerD(); d.nivel = n; guardarD(d); },
    async pagar() { throw new Error('En la demostración no se cobra. En tu panel real este botón abre el pago seguro de Wompi.'); },
    async categorias() { return leerD().categorias.slice().sort((a, b) => a.orden - b.orden); },
    async guardarCategoria(c) {
      const d = leerD(), nv = nvD(d), x = { ...c }; if (nv === 'esencial') { x.desde = null; x.hasta = null; } if (nv !== 'pro') x.nombre_en = '';
      if (!x.id) { if (d.categorias.length >= 40) throw new Error('Máximo 40 categorías.'); x.id = uid(); x.orden = d.categorias.length ? Math.max(...d.categorias.map(o => o.orden)) + 1 : 0; x.activo = x.activo !== false; d.categorias.push(x); }
      else d.categorias = d.categorias.map(o => o.id === x.id ? { ...o, ...x } : o);
      guardarD(d); return x;
    },
    async borrarCategoria(id) { const d = leerD(); d.categorias = d.categorias.filter(c => c.id !== id); d.platos.forEach(p => { if (p.categoria_id === id) p.categoria_id = null; }); guardarD(d); },
    async ordenarCategorias(ids) { const d = leerD(); d.categorias.forEach(c => { const i = ids.indexOf(c.id); if (i >= 0) c.orden = i; }); guardarD(d); },
    async platos() { return leerD().platos.slice().sort((a, b) => a.orden - b.orden); },
    async guardarPlato(p) {
      const d = leerD(), nv = nvD(d), x = limpiarPlato({ ...p }, nv);
      if (!x.id) { const lim = LIMP[nv]; if (d.platos.length >= lim) throw new Error('Tu plan permite hasta ' + lim + ' platos. Sube de plan para agregar más.'); x.id = uid(); x.orden = d.platos.length ? Math.max(...d.platos.map(o => o.orden)) + 1 : 0; d.platos.push(x); }
      else d.platos = d.platos.map(o => o.id === x.id ? { ...o, ...x } : o);
      guardarD(d); return x;
    },
    async borrarPlato(id) { const d = leerD(); d.platos = d.platos.filter(o => o.id !== id); guardarD(d); },
    async ordenarPlatos(ids) { const d = leerD(); d.platos.forEach(c => { const i = ids.indexOf(c.id); if (i >= 0) c.orden = i; }); guardarD(d); },
    async subirFoto(file) { return { g: await aDataUrl(await procesar(file, 900, .72)), t: await aDataUrl(await procesar(file, 400, .7)) }; },
    async subirImagen(file, max) { return aDataUrl(await procesar(file, max || 320, .8)); },
    async quitarFotos() {},
    async estadisticas(desde, hasta) { const d = leerD(); return calcEst(d.pedidos, d.visitas, desde, hasta, nvD(d)); },
    async pedidosCsv(desde, hasta) { const d = leerD(); if (nvD(d) !== 'pro') throw new Error('Exportar pedidos está disponible en el plan Pro.'); return d.pedidos.filter(p => { const k = String(p.creado).slice(0, 10); return k >= desde && k <= hasta; }); },
    enlace() { return 'index.html?demo=1'; },
    reiniciar() { localStorage.removeItem(KD); },
  };

  /* ─────────── MODO SUPABASE ─────────── */
  const KS = 'menu-sb-sesion';
  let ses = null; try { ses = JSON.parse(localStorage.getItem(KS)); } catch {}
  const guardarSes = s => { ses = s; s ? localStorage.setItem(KS, JSON.stringify(s)) : localStorage.removeItem(KS); };
  const H = (auth, extra) => ({ apikey: C.supabaseKey, Authorization: 'Bearer ' + (auth && ses ? ses.access_token : C.supabaseKey), ...extra });

  /* Enlaces de los correos (confirmar cuenta / recuperar clave): llegan con el token en el # de la URL */
  const volver = () => location.origin + location.pathname.replace(/[^/]*$/, '') + 'panel.html';
  let hashP = null, recup = false, recTok = null;
  (() => {
    const h = location.hash; if (!/access_token=|error_code=|token_hash=/.test(h)) return;
    const q = new URLSearchParams(h.slice(1)); history.replaceState(null, '', location.pathname + location.search);
    if (!q.get('access_token') && !q.get('token_hash')) { window.__authError = 'El enlace ya no es válido o venció. Pide uno nuevo desde «Olvidé mi contraseña» o vuelve a registrarte.'; return; }
    recup = q.get('type') === 'recovery';
    hashP = (async () => {
      try {
        if (q.get('token_hash')) { /* enlace propio del correo: se valida aquí, sin pasar por supabase.co */
          const v = await fetch(base + '/auth/v1/verify', { method: 'POST', headers: { apikey: C.supabaseKey, 'Content-Type': 'application/json' }, body: JSON.stringify({ type: recup ? 'recovery' : 'email', token_hash: q.get('token_hash') }) });
          if (!v.ok) throw 0;
          const j = await v.json(); if (!j.access_token) throw 0;
          q.set('access_token', j.access_token); q.set('refresh_token', j.refresh_token || ''); q.set('expires_in', String(j.expires_in || 3600)); if (j.expires_at) q.set('expires_at', String(j.expires_at));
        }
        const t = q.get('access_token');
        const r = await fetch(base + '/auth/v1/user', { headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + t } });
        if (!r.ok) throw 0;
        const yo = await r.json(); /* desde el portal Mi cuenta (sso): si este panel ya tenía la sesión de esta misma persona, se conserva */
        if (!(q.get('sso') && ses && ses.refresh_token && ses.user && ses.user.id === yo.id)) guardarSes({ access_token: t, refresh_token: q.get('refresh_token') || '', expires_at: Number(q.get('expires_at')) || Math.floor(Date.now() / 1000) + Number(q.get('expires_in') || 3600), token_type: 'bearer', user: yo });
        if (recup) recTok = t;
        if (recup) document.addEventListener('DOMContentLoaded', clavePide); if (recup && document.readyState !== 'loading') clavePide();
      } catch { window.__authError = 'El enlace ya no es válido o venció. Pide uno nuevo desde «Olvidé mi contraseña».'; setTimeout(() => { const e = document.getElementById('lErr'); if (e) e.textContent = window.__authError; }, 600); }
    })();
  })();
  document.addEventListener('DOMContentLoaded', () => { if (window.__authError) setTimeout(() => { const e = document.getElementById('lErr'); if (e) e.textContent = window.__authError; }, 400); });
  function clavePide() {
    if (document.getElementById('npw')) return;
    const d = document.createElement('dialog'); d.id = 'npw';
    d.style.cssText = 'border:0;border-radius:16px;padding:22px;max-width:360px;width:calc(100% - 32px);font:inherit';
    d.innerHTML = '<form method="dialog" style="display:grid;gap:12px"><h2 style="margin:0;font-size:20px">Crea tu nueva contraseña</h2><p style="margin:0;font-size:14px;opacity:.75">Escribe la contraseña con la que vas a entrar de ahora en adelante.</p><input id="npwIn" type="password" autocomplete="new-password" minlength="8" placeholder="Mínimo 8 caracteres" style="padding:12px;border:1px solid #8888;border-radius:10px;font:inherit;background:transparent;color:inherit"><div id="npwErr" style="color:#c0392b;font-size:13px;min-height:16px"></div><button id="npwGo" type="submit" style="padding:12px;border:0;border-radius:10px;background:#c0262d;color:#fff;font:inherit;font-weight:700;cursor:pointer">Guardar contraseña</button></form>';
    document.body.appendChild(d); d.addEventListener('cancel', e => e.preventDefault()); d.showModal();
    d.querySelector('form').onsubmit = async e => {
      e.preventDefault(); const p = document.getElementById('npwIn').value, er = document.getElementById('npwErr');
      if (p.length < 8) { er.textContent = 'Usa al menos 8 caracteres.'; return; }
      const tok = recTok || (ses && ses.access_token); if (!tok) { er.textContent = 'El enlace ya no es válido. Pide uno nuevo desde «Olvidé mi contraseña».'; return; }
      const b = document.getElementById('npwGo'); b.disabled = true; b.textContent = 'Guardando…';
      try {
        const r = await fetch(base + '/auth/v1/user', { method: 'PUT', headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + tok, 'Content-Type': 'application/json' }, body: JSON.stringify({ password: p }) });
        if (!r.ok) { let m = ''; try { const j = await r.json(); m = j.msg || j.message || ''; } catch {} if (/different from the old/i.test(m)) m = 'Usa una contraseña distinta a la anterior.'; else if (m) m = 'No se pudo guardar: ' + m; er.textContent = m || 'No se pudo guardar. Pide un enlace nuevo.'; b.disabled = false; b.textContent = 'Guardar contraseña'; return; }
      } catch { er.textContent = 'Sin conexión. Inténtalo de nuevo.'; b.disabled = false; b.textContent = 'Guardar contraseña'; return; }
      recTok = null; d.querySelector('form').innerHTML = '<h2 style="margin:0;font-size:20px">Contraseña guardada</h2><p style="margin:0;font-size:14px;opacity:.75">Ya puedes entrar con tu correo y la nueva contraseña.</p><button type="button" id="npwOk" style="padding:12px;border:0;border-radius:10px;background:#c0262d;color:#fff;font:inherit;font-weight:700;cursor:pointer">Continuar</button>';
      document.getElementById('npwOk').onclick = () => { d.close(); d.remove(); location.reload(); };
    };
  }
  async function falla(r) {
    let m = ''; try { const j = await r.json(); m = j.msg || j.message || j.error_description || j.error || ''; } catch {}
    throw new Error(traducir(m) || 'Error ' + r.status);
  }
  const traducir = m => ({
    'Invalid login credentials': 'Correo o contraseña incorrectos.',
    'Email not confirmed': 'Falta confirmar tu correo. Revisa tu bandeja de entrada.',
    'User already registered': 'Ese correo ya tiene cuenta.',
  }[m] || (m));
  async function refrescar() {
    if (!ses || !ses.refresh_token) return false;
    const r = await fetch(base + '/auth/v1/token?grant_type=refresh_token', { method: 'POST', headers: { apikey: C.supabaseKey, 'Content-Type': 'application/json' }, body: JSON.stringify({ refresh_token: ses.refresh_token }) });
    if (!r.ok) { guardarSes(null); return false; }
    guardarSes(await r.json()); return true;
  }
  async function api(path, o = {}, auth = true) {
    const hacer = () => fetch(base + path, { ...o, headers: H(auth, o.headers) });
    let r = await hacer();
    if (r.status === 401 && auth && await refrescar()) r = await hacer();
    if (!r.ok) await falla(r);
    return r.status === 204 ? null : r.headers.get('content-type')?.includes('json') ? r.json() : r;
  }
  const J = { 'Content-Type': 'application/json' };
  const pub = p => `${base}/storage/v1/object/public/fotos/${p}`;
  let miN = null;


  const sb = {
    modo: 'supabase',
    async publico(slug) {
      const n = (await api('/rest/v1/mn_negocios?select=*&slug=eq.' + encodeURIComponent(slug) + '&publicado=eq.true&limit=1', {}, false))[0];
      if (!n) return { negocio: null, categorias: [], platos: [] };
      n.nivel_efectivo = nivelDe(n);
      const [c, p] = await Promise.all([
        api('/rest/v1/mn_categorias?select=*&activo=eq.true&order=orden.asc&negocio_id=eq.' + n.id, {}, false),
        api('/rest/v1/mn_platos?select=*&oculto=eq.false&order=orden.asc&negocio_id=eq.' + n.id, {}, false)]);
      return { negocio: n, categorias: c, platos: p };
    },
    async visita(slug) { try { await api('/rest/v1/rpc/mn_visita', { method: 'POST', headers: J, body: JSON.stringify({ p_slug: slug }) }, false); } catch {} },
    async pedido(slug, tipo, mesa, items, cli) { return api('/rest/v1/rpc/mn_pedido', { method: 'POST', headers: J, body: JSON.stringify({ p_slug: slug, p_tipo: tipo, p_mesa: mesa || '', p_items: items, p_cliente: cli || {} }) }, false); },
    async ticket(codigo) { return api('/rest/v1/rpc/mn_ticket', { method: 'POST', headers: J, body: JSON.stringify({ p_codigo: codigo }) }, false); },
    async pedirCuenta(codigo, metodo) { return api('/rest/v1/rpc/mn_pedir_cuenta', { method: 'POST', headers: J, body: JSON.stringify({ p_codigo: codigo, p_metodo: metodo || '' }) }, false); },
    async pagarEnLinea(codigo, cuenta) {
      const r = await fetch(base + '/functions/v1/menu-pago', { method: 'POST', headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + C.supabaseKey, 'Content-Type': 'application/json' }, body: JSON.stringify({ accion: 'crear', codigo, cuenta: !!cuenta }) });
      let j = {}; try { j = await r.json(); } catch {}
      if (!r.ok || !j.signature) throw new Error(j.error || 'No se pudo iniciar el pago. Inténtalo de nuevo.');
      const vuelta = location.origin + location.pathname.replace(/[^/]*$/, '') + 'ticket.html?t=' + encodeURIComponent(codigo) + (Q.get('n') ? '&n=' + encodeURIComponent(Q.get('n')) : '');
      const q = [['public-key', j.publicKey], ['currency', j.currency], ['amount-in-cents', String(j.amountInCents)], ['reference', j.reference], ['signature:integrity', j.signature], ['redirect-url', vuelta]];
      location.href = 'https://checkout.wompi.co/p/?' + q.map(([k, v]) => k + '=' + encodeURIComponent(v)).join('&');
      return { redirigiendo: true };
    },
    async verificarPago(codigo, tx) {
      const r = await fetch(base + '/functions/v1/menu-pago', { method: 'POST', headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + C.supabaseKey, 'Content-Type': 'application/json' }, body: JSON.stringify({ accion: 'verificar', codigo, tx }) });
      try { return await r.json(); } catch { return {}; }
    },
    async wompiEstado() { return api('/rest/v1/rpc/mn_wompi_estado', { method: 'POST', headers: J, body: '{}' }); },
    async wompiGuardar(pub, integ) { const r = await api('/rest/v1/rpc/mn_wompi_guardar', { method: 'POST', headers: J, body: JSON.stringify({ p_publica: pub, p_integridad: integ || '' }) }); miN = null; return r; },
    async wompiQuitar() { await api('/rest/v1/rpc/mn_wompi_quitar', { method: 'POST', headers: J, body: '{}' }); miN = null; return true; },
    async ordenes() {
      const n = await sb.miNegocio(); if (!n) return { pedidos: [], cuentas: [] };
      const desde = new Date(Date.now() - 18 * 36e5).toISOString();
      const [pedidos, cuentas] = await Promise.all([
        api('/rest/v1/mn_pedidos?select=*&negocio_id=eq.' + n.id + '&numero=not.is.null&creado=gte.' + encodeURIComponent(desde) + '&order=creado.asc'),
        api('/rest/v1/mn_cuentas?select=*&abierta=eq.true&negocio_id=eq.' + n.id)]);
      return { pedidos, cuentas };
    },
    async actualizarOrden(id, cambios) { const x = {}; ['estado', 'pagado', 'metodo'].forEach(k => { if (k in cambios) x[k] = cambios[k]; }); await api('/rest/v1/mn_pedidos?id=eq.' + id, { method: 'PATCH', headers: { ...J, Prefer: 'return=minimal' }, body: JSON.stringify(x) }); },
    async cerrarCuenta(id) { await api('/rest/v1/rpc/mn_cerrar_cuenta', { method: 'POST', headers: J, body: JSON.stringify({ p_id: id }) }); },
    async sesion() { if (hashP) await hashP; if (!ses) return null; if (ses.expires_at && ses.expires_at * 1000 < Date.now() + 30000 && !(await refrescar())) return null; return ses ? { email: ses.user?.email || '' } : null; },
    async entrar(email, pass) {
      const r = await fetch(base + '/auth/v1/token?grant_type=password', { method: 'POST', headers: { apikey: C.supabaseKey, ...J }, body: JSON.stringify({ email, password: pass }) });
      if (!r.ok) await falla(r); guardarSes(await r.json()); miN = null; return { email };
    },
    async registrar(email, pass, nombre, persona) {
      const r = await fetch(base + '/auth/v1/signup?redirect_to=' + encodeURIComponent(volver()), { method: 'POST', headers: { apikey: C.supabaseKey, ...J }, body: JSON.stringify({ email, password: pass, data: { negocio: nombre || '', nombre: persona || '' } }) });
      if (!r.ok) await falla(r); const j = await r.json();
      const ids = (j.user && j.user.identities) || j.identities;
      if (!j.access_token && Array.isArray(ids) && ids.length === 0) throw new Error('Ese correo ya tiene una cuenta de Devans. Pulsa «Ya tengo cuenta» y entra con tu contraseña (o usa «Olvidé mi contraseña»).');
      if (!j.access_token) throw new Error('Cuenta creada. Te enviamos un correo para confirmarla (revisa también spam); ábrelo y luego entra aquí.');
      guardarSes(j); miN = null;
      await sb.guardarNegocio({ nombre: nombre || email.split('@')[0] }); return { email };
    },
    async recuperar(email) {
      const r = await fetch(base + '/auth/v1/recover?redirect_to=' + encodeURIComponent(volver()), { method: 'POST', headers: { apikey: C.supabaseKey, ...J }, body: JSON.stringify({ email }) });
      if (!r.ok) await falla(r);
    },
    async salir() { if (!recTok) try { await api('/auth/v1/logout', { method: 'POST' }); } catch {} guardarSes(null); miN = null; },
    async miNegocio(fresco) {
      if (miN && !fresco) return miN;
      const u = ses?.user?.id; if (!u) throw new Error('Sin sesión');
      miN = (await api('/rest/v1/mn_negocios?select=*&user_id=eq.' + u + '&limit=1'))[0] || null;
      /* Cuenta confirmada por correo: crea el negocio con el nombre que puso al registrarse */
      const md = ses.user?.user_metadata || {};
      if (!miN && md.negocio && !sb._creando) { sb._creando = true; try { await sb.guardarNegocio({ nombre: md.negocio }); } catch {} finally { sb._creando = false; } }
      return miN;
    },
    async guardarNegocio(n) {
      const actual = await sb.miNegocio().catch(() => null);
      const x = { ...n }; ['id', 'user_id', 'plan', 'nivel', 'activo_hasta', 'creado', 'slug'].forEach(k => delete x[k]);
      if (!actual) {
        const slug = slugify(n.slug || n.nombre) + '-' + Math.random().toString(36).slice(2, 6);
        const r = await api('/rest/v1/mn_negocios', { method: 'POST', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify({ user_id: ses.user.id, slug, ...x }) });
        return (miN = r[0]);
      }
      const r = await api('/rest/v1/mn_negocios?id=eq.' + actual.id, { method: 'PATCH', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify(x) });
      return (miN = r[0]);
    },
    async borrarNegocio() {
      const n = await sb.miNegocio(); if (!n) return;
      const p = await sb.platos(); await sb.quitarFotos(p.map(x => x.foto).filter(Boolean).concat([{ g: n.foto_url }, { g: n.portada_url }]));
      await api('/rest/v1/mn_negocios?id=eq.' + n.id, { method: 'DELETE' });
      await sb.salir();
    },
    async nivel() { return nivelDe(await sb.miNegocio()); },
    async pagar(slug, nivel, periodo) {
      const r = await fetch(base + '/functions/v1/wompi-firma', { method: 'POST', headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + C.supabaseKey, 'Content-Type': 'application/json' }, body: JSON.stringify({ producto: 'menu', slug, nivel, periodo }) });
      let j = {}; try { j = await r.json(); } catch {}
      if (!r.ok || !j.signature) throw new Error(j.error || 'No se pudo iniciar el pago. Inténtalo de nuevo.');
      const q = [['public-key', j.publicKey], ['currency', j.currency], ['amount-in-cents', String(j.amountInCents)], ['reference', j.reference], ['signature:integrity', j.signature], ['redirect-url', volver() + '?pago=1']];
      location.href = 'https://checkout.wompi.co/p/?' + q.map(([k, v]) => k + '=' + encodeURIComponent(v)).join('&');
    },
    async categorias() { const n = await sb.miNegocio(); return n ? api('/rest/v1/mn_categorias?select=*&order=orden.asc&negocio_id=eq.' + n.id) : []; },
    async guardarCategoria(c) {
      const n = await sb.miNegocio(); const x = { nombre: c.nombre, nombre_en: c.nombre_en || '', desde: c.desde || null, hasta: c.hasta || null, activo: c.activo !== false };
      if (c.id) return (await api('/rest/v1/mn_categorias?id=eq.' + c.id, { method: 'PATCH', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify(x) }))[0];
      const l = await sb.categorias(); x.orden = l.length ? Math.max(...l.map(o => o.orden)) + 1 : 0; x.negocio_id = n.id;
      return (await api('/rest/v1/mn_categorias', { method: 'POST', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify(x) }))[0];
    },
    async borrarCategoria(id) { await api('/rest/v1/mn_categorias?id=eq.' + id, { method: 'DELETE' }); },
    async ordenarCategorias(ids) { await Promise.all(ids.map((id, i) => api('/rest/v1/mn_categorias?id=eq.' + id, { method: 'PATCH', headers: J, body: JSON.stringify({ orden: i }) }))); },
    async platos() { const n = await sb.miNegocio(); return n ? api('/rest/v1/mn_platos?select=*&order=orden.asc&negocio_id=eq.' + n.id) : []; },
    async guardarPlato(p) {
      const n = await sb.miNegocio(); const x = { ...p, negocio_id: n.id }; delete x.creado;
      if ('categoria_id' in x && !x.categoria_id) x.categoria_id = null;
      ['precio_promo', 'promo_desde', 'promo_hasta'].forEach(k => { if (k in x && (x[k] === '' || x[k] == null)) x[k] = null; });
      if (!x.id) { delete x.id; const l = await sb.platos(); x.orden = l.length ? Math.max(...l.map(o => o.orden)) + 1 : 0; }
      const r = x.id
        ? await api('/rest/v1/mn_platos?id=eq.' + x.id, { method: 'PATCH', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify(x) })
        : await api('/rest/v1/mn_platos', { method: 'POST', headers: { ...J, Prefer: 'return=representation' }, body: JSON.stringify(x) });
      return r[0];
    },
    async borrarPlato(id, foto) { await api('/rest/v1/mn_platos?id=eq.' + id, { method: 'DELETE' }); if (foto) sb.quitarFotos([foto]); },
    async ordenarPlatos(ids) { await Promise.all(ids.map((id, i) => api('/rest/v1/mn_platos?id=eq.' + id, { method: 'PATCH', headers: J, body: JSON.stringify({ orden: i }) }))); },
    async subirFoto(file) {
      const n = await sb.miNegocio(); const id = uid().slice(0, 10);
      const g = await procesar(file, 1100, .8), t = await procesar(file, 440, .76);
      const rG = `${n.id}/menu/${id}.${ext(g)}`, rT = `${n.id}/menu/${id}-t.${ext(t)}`;
      for (const [ruta, b] of [[rG, g], [rT, t]]) await api('/storage/v1/object/fotos/' + ruta, { method: 'POST', headers: { 'Content-Type': b.type, 'cache-control': 'max-age=31536000' }, body: b });
      return { g: pub(rG), t: pub(rT) };
    },
    async subirImagen(file, max) {
      const n = await sb.miNegocio(); const b = await procesar(file, max || 320, .82); const ruta = `${n.id}/marca-${Date.now().toString(36)}.${ext(b)}`;
      await api('/storage/v1/object/fotos/' + ruta, { method: 'POST', headers: { 'Content-Type': b.type }, body: b }); return pub(ruta);
    },
    async quitarFotos(fotos) {
      const rutas = fotos.flatMap(f => [f && f.g, f && f.t]).filter(u => u && u.includes('/object/public/fotos/')).map(u => decodeURIComponent(u.split('/object/public/fotos/')[1]));
      if (rutas.length) try { await api('/storage/v1/object/fotos', { method: 'DELETE', headers: J, body: JSON.stringify({ prefixes: rutas }) }); } catch {}
    },
    async estadisticas(desde, hasta) { return api('/rest/v1/rpc/mn_estadisticas', { method: 'POST', headers: J, body: JSON.stringify({ p_desde: desde, p_hasta: hasta }) }); },
    async pedidosCsv(desde, hasta) { return api('/rest/v1/rpc/mn_pedidos_csv', { method: 'POST', headers: J, body: JSON.stringify({ p_desde: desde, p_hasta: hasta }) }); },
    enlace(slug) { return 'index.html?n=' + slug; },
  };

  window.Store = SB ? sb : demo;
  const MARCAS = [['#d7192a','Rojo'],['#1d4ed8','Azul'],['#0e7c6b','Verde azulado'],['#7c3aed','Violeta'],['#db2777','Rosa'],['#ea580c','Naranja'],['#a16207','Dorado'],['#3f3f46','Grafito']];
  const FUENTES = {
    moderna: { n: 'Moderna', d: 'La actual: fuerte y limpia' },
    elegante: { n: 'Elegante', d: 'Títulos con serif', h: 'Playfair Display', b: 'Inter', g: 'Playfair+Display:wght@600;800&family=Inter:wght@400;500;600;700' },
    deportiva: { n: 'Deportiva', d: 'Compacta y potente', h: 'Oswald', b: 'Inter', g: 'Oswald:wght@500;700&family=Inter:wght@400;500;600;700' },
    clasica: { n: 'Clásica', d: 'Serif tradicional', h: 'Merriweather', b: 'Merriweather', g: 'Merriweather:wght@400;700;900' }
  };
  const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
  const hex = a => '#' + a.map(v => Math.round(v).toString(16).padStart(2, '0')).join('');
  const lum = a => { const f = a.map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }); return 0.2126 * f[0] + 0.7152 * f[1] + 0.0722 * f[2]; };
  const contr = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
  const mezcla = (a, b, p) => a.map((v, i) => v + (b[i] - v) * p);
  function coloresMarca(h) {
    const base = rgb(h), blanco = [255, 255, 255], negro = [0, 0, 0], osc = [15, 16, 18];
    let l = base; for (let p = 0; contr(l, blanco) < 4.5 && p < 1; p += 0.04) l = mezcla(base, negro, p);
    let d = base; for (let p = 0; contr(d, osc) < 5 && p < 1; p += 0.04) d = mezcla(base, blanco, p);
    return { l: hex(l), d: hex(d) };
  }
  function aplicarMarca(n) {
    n = n || {};
    let st = document.getElementById('marca-css');
    if (!st) { st = document.createElement('style'); st.id = 'marca-css'; document.head.appendChild(st); }
    let css = '';
    if (/^#[0-9a-f]{6}$/i.test(n.color_marca || '')) { const c = coloresMarca(n.color_marca); css += ':root{--red:' + c.l + ';--red-ink:light-dark(' + c.l + ',' + c.d + ')}'; }
    const f = FUENTES[n.fuente];
    if (f && f.g) {
      let lk = document.getElementById('marca-font');
      if (!lk) { lk = document.createElement('link'); lk.id = 'marca-font'; lk.rel = 'stylesheet'; document.head.appendChild(lk); }
      lk.href = 'https://fonts.googleapis.com/css2?family=' + f.g + '&display=swap';
      css += ":root{--fh:'" + f.h + "';--fb:'" + f.b + "'}";
    }
    st.textContent = css;
  }

  function vigencia(n) {
    if (!n || !n.activo_hasta) return null;
    const dias = Math.ceil((new Date(n.activo_hasta) - Date.now()) / 864e5), prueba = n.plan !== 'activo';
    let estado, texto;
    if (n.plan === 'pausado' || dias <= -3) { estado = 'pausa'; texto = 'Tu menú está en pausa por vencimiento. Tus datos están guardados y todo se reactiva apenas pagues.'; }
    else if (dias <= 0) { estado = 'gracia'; texto = 'Tu plan venció. Tu menú se pausa en ' + (3 + dias) + (3 + dias === 1 ? ' día' : ' días') + ' si no lo pagas.'; }
    else if (dias <= 7) { estado = 'pronto'; texto = (prueba ? 'Tu prueba gratis termina' : 'Tu plan vence') + ' en ' + dias + (dias === 1 ? ' día.' : ' días.'); }
    else if (prueba) { estado = 'prueba'; texto = 'Prueba gratis: te quedan ' + dias + ' días, con todas las funciones.'; }
    else return { estado: 'ok', dias };
    return { estado, dias, texto };
  }
  window.Store.util = { slugify, aplicarMarca, vigencia, MARCAS, FUENTES, nivelDe, precioAhora, extraOps, enFranja, hhmm, t5, LIMP };
})();
