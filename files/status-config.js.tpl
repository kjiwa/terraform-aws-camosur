// Shell configuration for the status page. The status command hands out a link
// to /signin, which stores the token under tokenKey.
window.STATUS_CONFIG = {
  pathPrefix: '/status',
  title: 'camosur status',
  authHeader: ${jsonencode(auth_header)},
  tokenKey: ${jsonencode(token_key)},
  signInUrl: '/signin',
  disabledPanels: ['backups', 'deployment', 'cost', 'host_metrics', 'bedrock', 'storage'],
};
