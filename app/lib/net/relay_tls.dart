import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'relay_config.dart';

class _RelayHttpOverrides extends HttpOverrides {
  _RelayHttpOverrides(this._context);

  final SecurityContext _context;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(_context);
    client.badCertificateCallback = (certificate, host, port) =>
        host == relayHost &&
        port == relayPort &&
        sha256.convert(certificate.der).toString() == relayLeafSha256;
    return client;
  }
}

/// Trusts the relay's private CA for every `dart:io` `HttpClient`, which also
/// covers the relay's REST calls and its control WebSocket. Dart ships its own
/// BoringSSL trust store on Android and ignores the platform network security
/// config, so a CA installed on the phone is not enough.
Future<void> installRelayTrust() async {
  final context = SecurityContext(withTrustedRoots: true);
  try {
    final data = await rootBundle.load('assets/dsh_relay_ca.crt');
    context.setTrustedCertificatesBytes(data.buffer.asUint8List());
  } catch (_) {
    // A missing or unreadable asset must not stop the app; the pin still only
    // ever matches the relay's own certificate.
  }
  HttpOverrides.global = _RelayHttpOverrides(context);
}
