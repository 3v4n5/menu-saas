// Pago en línea del menú digital con la cuenta de Wompi DE CADA RESTAURANTE (plan Pro).
// El dinero va directo al restaurante. Devans solo firma la orden con la llave de integridad
// que el restaurante guardó (nunca sale del servidor) y confirma el pago preguntándole a Wompi.
//
//  POST { accion: "crear", codigo, cuenta? }      → datos para abrir el checkout de Wompi
//  POST { accion: "verificar", codigo, tx }       → consulta la transacción en Wompi y la aplica
//  POST (evento de Wompi, "transaction.updated")  → igual: consulta la transacción y la aplica
//  URL de eventos para el restaurante: https://yuhygastwphvacjbxquh.supabase.co/functions/v1/menu-pago
//  Desplegar SIN "Verify JWT".
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });
function clavesServicio(): string[] {
  const out: string[] = [];
  try { const m = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); for (const v of Object.values(m)) if (typeof v === "string") out.push(v); } catch { /* sin llaves nuevas */ }
  const s = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"); if (s) out.push(s);
  return out;
}
const cab = (k: string) => (k.startsWith("eyJ") ? { apikey: k, Authorization: `Bearer ${k}` } : { apikey: k });
async function base(ruta: string, init: RequestInit = {}) {
  const url = Deno.env.get("SUPABASE_URL")!;
  let ultima: Response | null = null;
  for (const k of clavesServicio()) {
    ultima = await fetch(url + ruta, { ...init, headers: { ...(init.headers || {}), ...cab(k) } });
    if (ultima.status !== 401 && ultima.status !== 403) return ultima;
  }
  return ultima ?? new Response("sin llave", { status: 500 });
}
async function rpc(f: string, body: unknown) {
  const r = await base(`/rest/v1/rpc/${f}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  const t = await r.text();
  let j: any = null; try { j = JSON.parse(t); } catch { j = t; }
  return { ok: r.ok, status: r.status, data: j };
}
async function sha256(t: string) {
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(t));
  return [...new Uint8Array(h)].map((x) => x.toString(16).padStart(2, "0")).join("");
}
const apiWompi = (pub: string) => (pub.startsWith("pub_test_") ? "https://sandbox.wompi.co/v1" : "https://production.wompi.co/v1");

// Consulta la transacción en Wompi (con el modo del restaurante dueño de la referencia) y la aplica
async function confirmar(txId: string, refEsperada?: string) {
  if (!/^[A-Za-z0-9-]{5,80}$/.test(txId)) return { ok: false, error: "Transacción inválida." };
  // Primero averiguamos de qué restaurante es: probamos producción y, si no existe, pruebas.
  let tx: any = null;
  for (const api of ["https://production.wompi.co/v1", "https://sandbox.wompi.co/v1"]) {
    const w = await fetch(`${api}/transactions/${txId}`);
    if (w.ok) { tx = (await w.json())?.data; if (tx?.id) { tx._api = api; break; } }
  }
  if (!tx?.id) return { ok: false, error: "No encontramos la transacción en Wompi." };
  if (refEsperada && tx.reference !== refEsperada && !String(tx.reference).startsWith(refEsperada)) return { ok: false, error: "La transacción no corresponde a este pedido." };
  const neg = await rpc("mn_negocio_de_ref", { p_ref: tx.reference });
  if (!neg.ok || !neg.data) return { ok: false, error: "Referencia desconocida." };
  const ll = await rpc("mn_pago_llaves", { p_negocio: neg.data });
  if (!ll.ok || !ll.data?.publica) return { ok: false, error: "El restaurante no tiene Wompi conectado." };
  // La transacción debe venir del mismo ambiente (pruebas/producción) que las llaves del restaurante
  if (apiWompi(ll.data.publica) !== tx._api) return { ok: false, error: "La transacción es de otro ambiente de Wompi." };
  const r = await rpc("mn_pago_aplicar", { p_tx: { id: tx.id, reference: tx.reference, status: tx.status, amount_in_cents: tx.amount_in_cents, currency: tx.currency } });
  console.log("menu-pago", tx.reference, tx.status, r.status, JSON.stringify(r.data));
  return { ok: true, estado: tx.status, resultado: r.data };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);
  let b: any; try { b = await req.json(); } catch { return json({ error: "json" }, 400); }
  try {
    // Evento de Wompi
    if (b?.event) {
      if (b.event !== "transaction.updated") return json({ ok: true });
      const r = await confirmar(String(b?.data?.transaction?.id || ""));
      return json(r, r.ok ? 200 : 202);
    }
    const codigo = String(b?.codigo || "");
    if (!/^[a-f0-9]{16}$/.test(codigo)) return json({ error: "Pedido inválido." }, 400);

    if (b.accion === "crear") {
      const p = await rpc("mn_pago_preparar", { p_codigo: codigo, p_cuenta: !!b.cuenta });
      if (!p.ok) return json({ error: p.data?.message || "No se pudo preparar el pago." }, 400);
      const ll = await rpc("mn_pago_llaves", { p_negocio: p.data.negocio_id });
      if (!ll.ok || !ll.data?.activo) return json({ error: "Este restaurante no tiene pago en línea activo." }, 400);
      const { publica, integridad } = ll.data;
      const signature = await sha256(`${p.data.referencia}${p.data.centavos}COP${integridad}`);
      return json({ publicKey: publica, currency: "COP", amountInCents: p.data.centavos, reference: p.data.referencia, signature });
    }

    if (b.accion === "verificar") {
      const r = await confirmar(String(b?.tx || ""));
      return json(r, r.ok ? 200 : 400);
    }
    return json({ error: "Acción no válida." }, 400);
  } catch (e) {
    console.error("menu-pago", e);
    return json({ error: "No se pudo procesar el pago." }, 500);
  }
});
