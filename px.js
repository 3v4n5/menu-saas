/* Píxel de Meta (Devans web): solo cuenta un registro nuevo. No envía nombre, negocio ni correo. */
window.devansRegistro = function (servicio) {
  try {
    if (window.__devansReg) return; window.__devansReg = 1;
    var q = new URLSearchParams(location.search); ['nombre', 'negocio', 'email'].forEach(function (k) { q.delete(k); });
    history.replaceState(history.state, '', location.pathname + (q.toString() ? '?' + q : ''));
    !function(f,b,e,v,n,t,s){if(f.fbq)return;n=f.fbq=function(){n.callMethod?n.callMethod.apply(n,arguments):n.queue.push(arguments)};if(!f._fbq)f._fbq=n;n.push=n;n.loaded=!0;n.version='2.0';n.queue=[];t=b.createElement(e);t.async=!0;t.src=v;s=b.getElementsByTagName(e)[0];s.parentNode.insertBefore(t,s)}(window,document,'script','https://connect.facebook.net/en_US/fbevents.js');
    fbq('set', 'autoConfig', false, '3508101889351964');
    fbq('init', '3508101889351964');
    fbq('track', 'CompleteRegistration', { content_name: servicio });
  } catch (e) {}
};
