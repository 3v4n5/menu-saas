# Menú digital · Devans

Carta digital con QR y pedidos por WhatsApp para restaurantes, cafeterías y negocios de comida. Misma base que el catálogo y la agenda de Devans (Supabase, planes Esencial / Negocio / Pro, prueba gratis de 30 días, pago con Wompi, avisos de vencimiento).

- `index.html?n=slug` — menú público (`?mesa=4` para pedidos desde la mesa). Sin `?n` muestra el ejemplo.
- `panel.html` — panel del dueño (`?demo=1` abre la demostración).
- `carta.html?n=slug` — carta para imprimir con precios y QR.
- `mesas.html?n=slug` — QR de cada mesa para imprimir.
- `ticket.html?t=codigo` — ticket del cliente con el estado de su pedido en vivo (modo ticket, plan Negocio).
- `supabase/ordenes.sql` — pedidos con ticket: cobro en caja o al final, cuenta por mesa, pantalla de pedidos.
- `supabase/menu.sql` — tablas `mn_*`, reglas por plan y extensión de las funciones compartidas (`saas_activar`, `saas_resumen`, avisos).

| | Esencial $49.000 | Negocio $89.000 | Pro $149.000 |
|---|---|---|---|
| Platos | 80 | 300 | Sin límite |
| Fotos, etiquetas, agotado, QR, carta imprimible, pedidos por WhatsApp para llevar | ✓ | ✓ | ✓ |
| Opciones y adicionales, pedido en mesa, domicilio, categorías por horario, estadísticas | — | ✓ | ✓ |
| Pedidos con ticket, pantalla de pedidos, cobro en caja o al final, cuenta por mesa | — | ✓ | ✓ |
| Promociones / happy hour, carta en inglés, exportar pedidos | — | — | ✓ |

Sin comisión por pedido. QR generado con qrcode-generator (MIT).
