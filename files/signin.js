var t = (location.hash.match(/token=([^&]+)/) || [])[1];
if (t) {
  localStorage.setItem('__TOKEN_KEY__', decodeURIComponent(t));
  location.replace('/status');
} else {
  document.getElementById('m').textContent = 'Message the bot with: status';
}
