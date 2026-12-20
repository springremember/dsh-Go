// Template for lib/net/relay_config.dart (the real file is gitignored).
// Copy it there and fill in the self-hosted relay origin, its leaf certificate
// SHA-256 pin, and keep the CA at assets/dsh_relay_ca.crt.
const relayServerUrl = 'https://relay.example.com:443';
const relayHost = 'relay.example.com';
const relayPort = 443;
const relayLeafSha256 =
    '0000000000000000000000000000000000000000000000000000000000000000';
