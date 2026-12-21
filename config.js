// ─────────────────────────────────────────────────────────────
//  CONFIGURACIÓN — se edita una sola vez por instalación.
//  · Si supabaseUrl está vacío, todo corre en MODO DEMO (los datos viven
//    en el navegador, sirve para probar el panel sin servidor).
//  · supabaseKey es la clave "anon / publishable": está hecha para ser pública.
//    NUNCA pongas aquí la clave "service_role".
// ─────────────────────────────────────────────────────────────
window.CFG = {
  supabaseUrl: 'https://yuhygastwphvacjbxquh.supabase.co',
  supabaseKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inl1aHlnYXN0d3BodmFjamJ4cXVoIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc2MDE2NjEsImV4cCI6MjExMzE3NzY2MX0.lVPjliswujw0jeJfOCjM6a1AoyaMKTdXsZuZQjofG1c',
  slug: 'demo',             // negocio que muestra index.html (también se puede abrir con ?n=otro-slug)
  permitirRegistro: true,   // el panel muestra «Crear cuenta»: prueba gratis de 30 días
  marca: 'Menú',            // nombre del producto en el panel
  contactoWa: '573127921501',
};
