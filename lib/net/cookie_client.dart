import 'dart:convert';
import 'package:http/http.dart' as http;

/// Stores cookie name=value pairs and formats the Cookie header.
/// Handles multiple Set-Cookie headers merged into one string.
class CookieStore {
  final Map<String, String> _pairs = {}; // name -> value

  /// Parse Set-Cookie header blob(s) and upsert cookies.
  void absorbSetCookie(String? setCookieHeader) {
    if (setCookieHeader == null || setCookieHeader.isEmpty) return;

    // Split on comma + space only when it looks like cookie boundary.
    // Simpler: just regex name=value and ignore attributes.
    final attr = {'path','expires','max-age','domain','secure','httponly','samesite'};
    final rx = RegExp(r'([^=;,\s]+)=([^;,\r\n]+)'); // name=value tokens

    for (final m in rx.allMatches(setCookieHeader)) {
      final name = (m.group(1) ?? '').trim();
      final value = (m.group(2) ?? '').trim();
      if (name.isEmpty) continue;
      if (attr.contains(name.toLowerCase())) continue;
      _pairs[name] = value; // upsert
    }
  }

  /// Returns `name=value; name2=value2` or empty string.
  String get headerValue {
    if (_pairs.isEmpty) return '';
    return _pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  bool get isEmpty => _pairs.isEmpty;

  Map<String, String> toJson() => _pairs;
  void fromJson(Map<String, dynamic> j) {
    _pairs.clear();
    j.forEach((k, v) => _pairs[k] = v.toString());
  }
}

/// An http.Client that automatically attaches the Cookie header and
/// records Set-Cookie from every response.
class CookieClient extends http.BaseClient {
  final http.Client _inner;
  final CookieStore store;

  CookieClient(this.store, [http.Client? inner]) : _inner = inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final cookieHeader = store.headerValue;
    if (cookieHeader.isNotEmpty) {
      request.headers['Cookie'] = cookieHeader;
    }
    final resp = await _inner.send(request);
    // Capture Set-Cookie (may be merged into one header key)
    final setCookie = resp.headers['set-cookie'];
    if (setCookie != null && setCookie.isNotEmpty) {
      store.absorbSetCookie(setCookie);
    }
    return resp;
  }

  @override
  void close() => _inner.close();
}
