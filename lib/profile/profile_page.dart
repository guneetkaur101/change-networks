// lib/profile/profile_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io'; // for HttpHeaders

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth_provider.dart';
import 'profile_api.dart'; // for Profile model + EncryptionHelper

/// ---------------------------------------------------------------------------
/// CACHING (fast in-memory + persistent storage)
/// ---------------------------------------------------------------------------
class _ProfileCache {
  static const _kProfile = 'profile_cache_v1';
  static const _kFetchTs = 'profile_cache_ts_v1';
  static Profile? memory;
  static DateTime? memoryTs;

  static Future<void> save(Profile p) async {
    memory = p;
    memoryTs = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kProfile, jsonEncode(_toJson(p)));
    await prefs.setString(_kFetchTs, memoryTs!.toIso8601String());
  }

  static Future<Profile?> load() async {
    if (memory != null) return memory;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kProfile);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final p = Profile.fromJson(j);
      memory = p;
      final ts = prefs.getString(_kFetchTs);
      if (ts != null) memoryTs = DateTime.tryParse(ts);
      return p;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _toJson(Profile p) {
    return {
      '_id': p.id,
      'fullName': p.fullName,
      'email': p.email,
      'whatsapp': p.whatsapp,
      'mobile': p.mobile,
      'dept': p.dept,
      'designation': p.designation,
      'status': p.status,
      'role': p.role,
      'softDelete': p.softDelete,
      'userProfilePic': p.userProfilePic,
      'access': p.access,
      'limits': {
        for (final e in p.limits.entries)
          e.key: {'limit': e.value.limit, 'count': e.value.count}
      },
      'createdAt': p.createdAt?.toUtc().toIso8601String(),
      'updatedAt': p.updatedAt?.toUtc().toIso8601String(),
      'lastLoggedIn': p.lastLoggedIn?.toUtc().toIso8601String(),
      'lastLoggedOut': p.lastLoggedOut?.toUtc().toIso8601String(),
    };
  }
}

/// ---------------------------------------------------------------------------
/// PROVIDER (uses cookie from AuthProvider + cache + periodic sync)
/// ---------------------------------------------------------------------------
class ProfileProvider extends ChangeNotifier {
  static const String _base = 'https://dev.api.change-networks.com/api/v1';
  // Same secret your backend expects for AES-256-CBC password payloads
  static const String _encSecret =
      '7a2d70b731859b495206127586f6d877fc0f6dd41ebae3eff951f7ba2e1fc97e';

  final AuthProvider _auth;
  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: _base,
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
      validateStatus: (s) => s != null && s >= 200 && s < 500,
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
    ),
  );

  ProfileProvider(this._auth) {
    _authListener = () {
      final nowCookie = _auth.cookie ?? '';
      if (nowCookie != _lastCookie) {
        _lastCookie = nowCookie;
        // On cookie change (login/logout), refresh immediately
        unawaited(_refreshFromServer());
      }
    };
    _auth.addListener(_authListener);
  }

  Profile? me;
  bool loading = false;
  String? authError;
  bool saving = false;
  bool changingPwd = false;

  Timer? _syncTimer;
  static const _syncEvery = Duration(seconds: 60);

  late final VoidCallback _authListener;
  String? _lastCookie;

  Map<String, String> _authHeaders() {
    final cookie = _auth.cookie;
    return {
      HttpHeaders.contentTypeHeader: 'application/json',
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  bool get _isLoggedInWithCookie =>
      (_auth.isLoggedIn) && ((_auth.cookie ?? '').isNotEmpty);

  Future<void> bootstrap() async {
    // Paint cached data instantly (if any)
    final cached = await _ProfileCache.load();
    if (cached != null) {
      me = cached;
      loading = false;
      notifyListeners();
    } else {
      loading = true;
      notifyListeners();
    }

    // First sync
    await _refreshFromServer();

    // Periodic sync to reflect server-side changes
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(_syncEvery, (_) => _refreshFromServer());
  }

  Future<void> _refreshFromServer() async {
    if (!_isLoggedInWithCookie) {
      // No cookie -> show unauth state but keep any cached view
      authError ??= 'Not authenticated (missing cookie).';
      if (loading) {
        loading = false;
        notifyListeners();
      }
      return;
    }

    try {
      final res = await _dio.get('/admin/me', options: Options(headers: _authHeaders()));
      if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300) {
        final root = res.data;
        if (root is Map && root['success'] == true && root['data'] is Map<String, dynamic>) {
          final fresh = Profile.fromJson(root['data'] as Map<String, dynamic>);
          final changed = me == null ||
              me!.updatedAt?.toIso8601String() != fresh.updatedAt?.toIso8601String() ||
              me!.id != fresh.id;

          me = fresh;
          await _ProfileCache.save(fresh);

          if (changed) notifyListeners();
          if (loading) {
            loading = false;
            notifyListeners();
          }
          authError = null;
          return;
        }
      }
      // Non-success
      authError = _extractMsg(res) ?? 'Failed to fetch profile';
      if (loading) {
        loading = false;
        notifyListeners();
      }
    } catch (e) {
      authError = e.toString();
      if (loading) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<String?> saveBasics({
    required String fullName,
    required String whatsapp,
    required String mobile,
    String userProfilePic = '',
  }) async {
    if (!_isLoggedInWithCookie) return 'Not authenticated';
    saving = true;
    notifyListeners();
    try {
      final res = await _dio.put(
        '/admin/edit_profile_level_v1',
        options: Options(headers: _authHeaders()),
        data: {
          'fullName': fullName.trim(),
          'whatsapp': whatsapp.trim(),
          'mobile': mobile.trim(),
          'userProfilePic': userProfilePic.trim(),
        },
      );
      if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300) {
        // Refresh immediately
        await _refreshFromServer();
        return null;
      }
      return _extractMsg(res) ?? 'Save failed';
    } on DioException catch (e) {
      return e.message ?? 'Failed to save';
    } catch (e) {
      return e.toString();
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<String?> changePassword({
    required String current,
    required String next,
    required String confirm,
  }) async {
    if (!_isLoggedInWithCookie) return 'Not authenticated';
    changingPwd = true;
    notifyListeners();
    try {
      // Encrypt using the same scheme as backend (ivHex:ctHex)
      final encCurrent = EncryptionHelper.encryptPassword(current, _encSecret);
      final encNew     = EncryptionHelper.encryptPassword(next, _encSecret);
      final encConfirm = EncryptionHelper.encryptPassword(confirm, _encSecret);

      final res = await _dio.put(
        '/admin/update-pwd',
        options: Options(headers: _authHeaders()),
        data: {
          'currentPassword': encCurrent,
          'newPassword': encNew,
          'confirmPassword': encConfirm,
        },
      );
      if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300) {
        return null;
      }
      return _extractMsg(res) ?? 'Change password failed';
    } on DioException catch (e) {
      return e.message ?? 'Failed to change password';
    } catch (e) {
      return e.toString();
    } finally {
      changingPwd = false;
      notifyListeners();
    }
  }

  String? _extractMsg(Response res) {
    final d = res.data;
    if (d is Map) {
      for (final k in const ['message', 'msg', 'error', 'detail', 'reason', 'status']) {
        final v = d[k];
        if (v is String && v.trim().isNotEmpty) return v;
        if (v is List && v.isNotEmpty) return v.join(', ');
      }
    } else if (d is String && d.trim().isNotEmpty) {
      return d;
    }
    return null;
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _auth.removeListener(_authListener);
    super.dispose();
  }
}

/// ---------------------------------------------------------------------------
/// SCREEN (uses AuthProvider cookie; no app bar)
/// ---------------------------------------------------------------------------
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      // Pull AuthProvider from the tree and hand it to ProfileProvider.
      create: (ctx) => ProfileProvider(ctx.read<AuthProvider>())..bootstrap(),
      child: const _Shell(),
    );
    // NOTE: Ensure AuthProvider is an ancestor Provider in your app.
  }
}

class _Shell extends StatelessWidget {
  const _Shell();

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<ProfileProvider>();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Header (bold)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Text(
                    'Profile',
                    style: Theme.of(context)
                        .textTheme
                        .headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.lock_reset, size: 22),
                    label: const Text('Change Password'),
                    onPressed: prov.me == null
                        ? null
                        : () {
                      showDialog(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => ChangeNotifierProvider.value(
                          value: context.read<ProfileProvider>(),
                          child: const _ChangePasswordDialog(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: prov.me == null && prov.loading
                  ? const Center(child: CircularProgressIndicator())
                  : prov.me == null
                  ? _AuthEmpty(
                onRetry: () => context.read<ProfileProvider>().bootstrap(),
                message: prov.authError,
              )
                  : const _ProfileBody(),
            ),
          ],
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// BODY (unchanged UI)
/// ---------------------------------------------------------------------------
class _ProfileBody extends StatefulWidget {
  const _ProfileBody();

  @override
  State<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends State<_ProfileBody> {
  // Edit controllers
  final _fullName = TextEditingController();
  final _whatsapp = TextEditingController();
  final _mobile = TextEditingController();
  final _pic = TextEditingController();
  bool _editing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final me = context.read<ProfileProvider>().me!;
    _fullName.text = me.fullName;
    _whatsapp.text = me.whatsapp;
    _mobile.text = me.mobile;
    _pic.text = me.userProfilePic;
  }

  @override
  void dispose() {
    _fullName.dispose();
    _whatsapp.dispose();
    _mobile.dispose();
    _pic.dispose();
    super.dispose();
  }

  String _dash(String v) => v.trim().isEmpty ? '—' : v.trim();

  @override
  Widget build(BuildContext context) {
    final me = context.watch<ProfileProvider>().me!;
    final theme = Theme.of(context);
    final isWide = MediaQuery.of(context).size.width > 1100;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        // Row 1: Profile + Contact (equal width)
        Flex(
          direction: isWide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              flex: 1,
              child: _Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(alignment: Alignment.topRight, child: _statusPill(me.status)),
                      const SizedBox(height: 8),
                      Center(
                        child: CircleAvatar(
                          radius: 72,
                          foregroundImage: (me.userProfilePic.isNotEmpty)
                              ? NetworkImage(me.userProfilePic)
                              : null,
                          child: me.userProfilePic.isEmpty
                              ? const Icon(Icons.person, size: 64)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Center(
                        child: Text(
                          me.fullName,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            _chip(Icons.badge, 'Role: ${_dash(me.role)}'),
                            _chip(Icons.workspace_premium, _dash(me.designation)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: SelectableText(
                              'User ID: ${me.id}',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'Copy ID',
                            icon: const Icon(Icons.copy, size: 22),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: me.id));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('User ID copied')),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(width: isWide ? 16 : 0, height: isWide ? 0 : 16),
            Flexible(
              flex: 1,
              child: _Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text('Contact Info', style: theme.textTheme.titleLarge),
                        const Spacer(),
                        OutlinedButton.icon(
                          icon: Icon(_editing ? Icons.close : Icons.edit, size: 22),
                          label: Text(_editing ? 'Close' : 'Edit'),
                          onPressed: () {
                            setState(() => _editing = !_editing);
                            if (!_editing) {
                              final m = context.read<ProfileProvider>().me!;
                              _fullName.text = m.fullName;
                              _whatsapp.text = m.whatsapp;
                              _mobile.text = m.mobile;
                              _pic.text = m.userProfilePic;
                            }
                          },
                        ),
                      ]),
                      const SizedBox(height: 14),
                      AnimatedCrossFade(
                        duration: const Duration(milliseconds: 180),
                        crossFadeState: _editing ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                        firstChild: Wrap(
                          spacing: 36,
                          runSpacing: 12,
                          children: [
                            _kv('Email', _dash(me.email), copyable: true, monospace: false),
                            _kv('Whatsapp', _dash(me.whatsapp), copyable: true),
                            _kv('Mobile', _dash(me.mobile), copyable: true),
                            _kv('Department', _dash(me.dept), monospace: false),
                            _kv('Designation', _dash(me.designation), monospace: false),
                          ],
                        ),
                        secondChild: Column(
                          children: [
                            _editField('Full name', _fullName),
                            const SizedBox(height: 12),
                            _editField('Whatsapp', _whatsapp, keyboardType: TextInputType.phone),
                            const SizedBox(height: 12),
                            _editField('Mobile', _mobile, keyboardType: TextInputType.phone),
                            const SizedBox(height: 12),
                            _editField('Profile picture URL', _pic),
                            const SizedBox(height: 16),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Consumer<ProfileProvider>(
                                builder: (_, p, __) => FilledButton.icon(
                                  icon: p.saving
                                      ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                      : const Icon(Icons.save, size: 22),
                                  onPressed: p.saving
                                      ? null
                                      : () async {
                                    final err = await p.saveBasics(
                                      fullName: _fullName.text,
                                      whatsapp: _whatsapp.text,
                                      mobile: _mobile.text,
                                      userProfilePic: _pic.text,
                                    );
                                    if (!mounted) return;
                                    if (err != null) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(content: Text(err)));
                                    } else {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Profile updated')));
                                      setState(() => _editing = false);
                                    }
                                  },
                                  label: const Text('Save Changes'),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // Row 2: Limits + Activity
        Flex(
          direction: isWide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              flex: 1,
              child: _Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: _LimitsBlock(me: me),
                ),
              ),
            ),
            SizedBox(width: isWide ? 16 : 0, height: isWide ? 0 : 16),
            Flexible(
              flex: 1,
              child: _Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: _ActivityBlock(me: me),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // --- helpers
  Widget _statusPill(String s) {
    if (s.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.green.withOpacity(.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.green, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, size: 16, color: Colors.green),
          const SizedBox(width: 6),
          Text(s, style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _editField(String label, TextEditingController c, {TextInputType? keyboardType}) {
    return TextFormField(
      controller: c,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _chip(IconData icon, String text) => Chip(
    side: BorderSide.none,
    avatar: Icon(icon, size: 22, color: Colors.green),
    label: Text(text, style: const TextStyle(color: Colors.black87)),
    backgroundColor: Colors.green.withOpacity(.08),
  );

  static Widget _kv(String k, String v, {bool copyable = false, bool monospace = true}) {
    final value = v.isEmpty ? '—' : v;
    final textWidget = SelectableText(
      value,
      style: TextStyle(fontFamily: monospace ? 'monospace' : null, fontSize: 16),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 440),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 150,
                child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
            const SizedBox(width: 12),
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: textWidget),
                  if (copyable && value != '—') ...[
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy, size: 20),
                      onPressed: () => Clipboard.setData(ClipboardData(text: value)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LimitsBlock extends StatelessWidget {
  final Profile me;
  const _LimitsBlock({required this.me});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Limits', style: theme.textTheme.titleLarge),
      const SizedBox(height: 14),
      if (me.limits.isEmpty)
        Text('No limits found', style: theme.textTheme.bodyMedium)
      else
        ...me.limits.entries.toList().asMap().entries.map((entry) {
          final idx = entry.key;
          final name = entry.value.key;
          final v = entry.value.value;
          final ratio = v.limit == 0 ? 0.0 : (v.count / v.limit).clamp(0, 1).toDouble();
          final barColor = idx.isEven ? Colors.blue : Colors.green;
          return Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(name, style: theme.textTheme.bodyLarge),
                Text('${v.count} / ${v.limit}', style: theme.textTheme.bodyLarge),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 10,
                  valueColor: AlwaysStoppedAnimation<Color>(barColor),
                  backgroundColor: Colors.black12,
                ),
              ),
            ]),
          );
        })
    ]);
  }
}

class _ActivityBlock extends StatelessWidget {
  final Profile me;
  const _ActivityBlock({required this.me});

  String _fmt(DateTime? dt) {
    if (dt == null) return '—';
    const m = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    final hh = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${m[dt.month - 1]} ${dt.year}, $hh:$mm $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Login Activity', style: theme.textTheme.titleLarge),
      const SizedBox(height: 14),
      _ProfileBodyState._kv('Last Logged In', _fmt(me.lastLoggedIn), monospace: false),
      _ProfileBodyState._kv('Last Logged Out', _fmt(me.lastLoggedOut), monospace: false),
      _ProfileBodyState._kv('Created', _fmt(me.createdAt), monospace: false),
      _ProfileBodyState._kv('Updated', _fmt(me.updatedAt), monospace: false),
      _ProfileBodyState._kv('Soft Delete', me.softDelete.isEmpty ? '—' : me.softDelete, monospace: false),
    ]);
  }
}

/// Card with stronger shadows
class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 12,
      margin: EdgeInsets.zero,
      shadowColor: Colors.black.withOpacity(0.16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: child,
    );
  }
}

/// ---------------------------------------------------------------------------
/// Change Password Dialog — unchanged UI (uses provider.changePassword)
/// ---------------------------------------------------------------------------
/// ---------------------------------------------------------------------------
/// Change Password Dialog — styled like AddCustomerDialog
/// ---------------------------------------------------------------------------

// Design tokens (mirrored from add_customer_dialog.dart)
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

// Local theme for the dialog
ThemeData _pwdTheme(BuildContext context) {
  final base = Theme.of(context);
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(primary: _primary),
    dividerColor: Colors.transparent,
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      hintStyle: TextStyle(color: _muted.withOpacity(.9)),
      labelStyle: const TextStyle(color: _muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      prefixIconColor: _muted,
      suffixIconColor: _muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _primary, width: 1.2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _text,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: _border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        foregroundColor: _text,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
  );
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final current = TextEditingController();
  final next = TextEditingController();
  final confirm = TextEditingController();

  bool showCurrent = false, showNext = false, showConfirm = false;

  double strength = 0; // 0..1
  bool meetsAll = false;

  @override
  void initState() {
    super.initState();
    next.addListener(_computeStrength);
  }

  @override
  void dispose() {
    current.dispose();
    next.dispose();
    confirm.dispose();
    super.dispose();
  }

  void _computeStrength() {
    final s = next.text;
    final hasLen = s.length >= 8;
    final hasUpper = RegExp(r'[A-Z]').hasMatch(s);
    final hasLower = RegExp(r'[a-z]').hasMatch(s);
    final hasNum = RegExp(r'\d').hasMatch(s);
    final hasSym = RegExp(r'[^\w\s]').hasMatch(s);
    final checks = [hasLen, hasUpper && hasLower, hasNum, hasSym];
    final score = checks.where((e) => e).length / checks.length;
    setState(() {
      strength = score;
      meetsAll = checks.every((e) => e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<ProfileProvider>();

    return Theme(
      data: _pwdTheme(context),
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header panel (matches AddCustomerDialog)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: _panelBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: Row(
                  children: [
                    const Text(
                      'Change Password',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: prov.changingPwd ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: _text),
                    ),
                  ],
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        _pwdField(
                          label: 'Old Password',
                          controller: current,
                          obscure: !showCurrent,
                          onToggle: () => setState(() => showCurrent = !showCurrent),
                          visible: showCurrent,
                        ),
                        const SizedBox(height: 10),
                        _pwdField(
                          label: 'New Password',
                          controller: next,
                          obscure: !showNext,
                          onToggle: () => setState(() => showNext = !showNext),
                          visible: showNext,
                        ),
                        const SizedBox(height: 10),
                        _pwdField(
                          label: 'Confirm New Password',
                          controller: confirm,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) return 'Required';
                            if (v != next.text) return 'Passwords do not match';
                            return null;
                          },
                          obscure: !showConfirm,
                          onToggle: () => setState(() => showConfirm = !showConfirm),
                          visible: showConfirm,
                        ),
                        const SizedBox(height: 12),

                        // Strength row (styled)
                        Row(
                          children: [
                            Icon(
                              meetsAll ? Icons.check_circle : Icons.check_circle_outline,
                              color: meetsAll ? Colors.green : _muted,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: strength,
                                  minHeight: 8,
                                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.green),
                                  backgroundColor: Colors.black12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              meetsAll ? 'Strong' : 'Weak',
                              style: TextStyle(
                                color: meetsAll ? Colors.green : Colors.red,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Minimum 8 characters, incl. uppercase, numbers, & symbols.',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: _text.withOpacity(.9)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
              Container(height: 1, color: _rowLine),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: prov.changingPwd ? null : () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: prov.changingPwd
                            ? null
                            : () async {
                          if (!(_formKey.currentState?.validate() ?? false)) return;
                          final err = await context.read<ProfileProvider>().changePassword(
                            current: current.text,
                            next: next.text,
                            confirm: confirm.text,
                          );
                          if (!mounted) return;
                          if (err != null) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(err)));
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Password updated')),
                            );
                            Navigator.pop(context);
                          }
                        },
                        child: prov.changingPwd
                            ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Update Password'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pwdField({
    required String label,
    required TextEditingController controller,
    String? Function(String?)? validator,
    required bool obscure,
    required VoidCallback onToggle,
    required bool visible,
  }) {
    return TextFormField(
      controller: controller,
      validator: validator ?? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
      obscureText: obscure,
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: IconButton(
          onPressed: onToggle,
          icon: Icon(visible ? Icons.visibility_off : Icons.visibility),
          tooltip: visible ? 'Hide' : 'Show',
        ),
      ),
    );
  }
}

/// Empty / unauthenticated state
class _AuthEmpty extends StatelessWidget {
  final VoidCallback onRetry;
  final String? message;
  const _AuthEmpty({required this.onRetry, this.message, super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Card(
        elevation: 12,
        shadowColor: Colors.black.withOpacity(0.16),
        margin: const EdgeInsets.all(24),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 56),
            const SizedBox(height: 12),
            Text('You are not authenticated or the session expired.',
                style: Theme.of(context).textTheme.titleMedium),
            if ((message ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(message!,
                  textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.login, size: 22),
                label: const Text('Login again')),
          ]),
        ),
      ),
    );
  }
}
