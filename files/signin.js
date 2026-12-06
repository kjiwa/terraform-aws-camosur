var t = (location.hash.match(/token=([^&]+)/) || [])[1];
if (t) {
  localStorage.setItem('camosur-token', decodeURIComponent(t));
  location.replace('/status');
} else {
  document.getElementById('m').textContent = 'Message the bot with: status';
}
