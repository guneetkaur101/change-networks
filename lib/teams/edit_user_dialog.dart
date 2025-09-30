import 'package:flutter/material.dart';
import 'package:change_user/teams/teams_api.dart';

// ===== CRM/WeightList UI tokens =====
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class EditUserDialog extends StatefulWidget {
  final User user;
  const EditUserDialog({super.key, required this.user});

  @override
  State<EditUserDialog> createState() => _EditUserDialogState();
}

class _EditUserDialogState extends State<EditUserDialog> {
  final _api = UsersApi.I;
  final _form = GlobalKey<FormState>();

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _whatsapp = TextEditingController();
  final _mobile = TextEditingController();
  final _designation = TextEditingController();
  final _password = TextEditingController();

  List<Department> _depts = const [];
  String? _deptName; // EDIT API expects department **name**
  String? _role;

  static const List<String> _roleOptions = ['admin', 'employee', 'manager', 'subAdmin'];

  bool _loadingDepts = true;
  bool _saving = false;

  String _normalizeRole(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    if (v == 'subadmin' || v == 'sub_admin') return 'subAdmin';
    if (v == 'admin' || v == 'employee' || v == 'manager') return v;
    return 'employee';
  }

  @override
  void initState() {
    super.initState();
    _name.text = widget.user.fullName;
    _email.text = widget.user.email;
    _designation.text = widget.user.designation;
    _deptName = widget.user.dept;
    _role = _normalizeRole(widget.user.role);
    _loadDepts();
  }

  @override
  void dispose() {
    _name.dispose(); _email.dispose(); _whatsapp.dispose();
    _mobile.dispose(); _designation.dispose(); _password.dispose();
    super.dispose();
  }

  Future<void> _loadDepts() async {
    try {
      final d = await _api.getDepartments();
      if (!mounted) return;
      setState(() { _depts = d; _loadingDepts = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingDepts = false);
      _snack('Failed to load departments', error: true);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? const Color(0xFFFF4A5B) : _primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      await _api.editUser(
        id: widget.user.id,
        fullName: _name.text.trim(),
        email: _email.text.trim(),
        whatsapp: _whatsapp.text.trim().isEmpty ? null : _whatsapp.text.trim(),
        mobile: _mobile.text.trim().isEmpty ? null : _mobile.text.trim(),
        deptName: (_deptName ?? '').trim(), // name, not id
        designation: _designation.text.trim(),
        role: _normalizeRole(_role),
        password: _password.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _snack('Failed to edit user', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ThemeData _theme(BuildContext context) {
    return Theme.of(context).copyWith(
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true, filled: true, fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)), labelStyle: const TextStyle(color: _muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _primary, width: 1.2)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _primary, foregroundColor: Colors.white, elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: _text, textStyle: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final safeRole = _roleOptions.contains(_normalizeRole(_role)) ? _normalizeRole(_role) : 'employee';
    final hasDept = _depts.any((d) => d.name == _deptName);
    final safeDeptName = hasDept ? _deptName : (_depts.isNotEmpty ? _depts.first.name : null);

    return Theme(
      data: _theme(context),
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: _panelBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Edit User', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
                ),
              ),

              // Body
              Flexible(
                child: _loadingDepts
                    ? const SizedBox(height: 180, child: Center(child: CircularProgressIndicator()))
                    : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                  child: Form(
                    key: _form,
                    child: Column(
                      children: [
                        _Section(
                          title: 'Basic Details',
                          child: _TwoCol(rows: [
                            [_fText('Full Name', _name, _req), _fEmail('Email', _email, _reqEmail)],
                          ]),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Contact',
                          child: _TwoCol(rows: [
                            [_fText('WhatsApp #', _whatsapp, null), _fText('Mobile #', _mobile, null)],
                          ]),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Organization',
                          child: _TwoCol(rows: [
                            [
                              _fDropdown<String>(
                                label: 'Department',
                                value: safeDeptName,
                                items: _depts.map((d) => DropdownMenuItem(value: d.name, child: Text(d.name))).toList(),
                                onChanged: (v) => setState(() => _deptName = v),
                                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
                              ),
                              _fDropdown<String>(
                                label: 'User Type',
                                value: safeRole,
                                items: _roleOptions.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                                onChanged: (v) => setState(() => _role = _normalizeRole(v)),
                                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
                              ),
                            ],
                            [_fText('Designation', _designation, _req), null],
                          ]),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Security',
                          child: _TwoCol(rows: [
                            [_fPassword('New Password (optional)', _password, null), null],
                          ]),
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
                    const Spacer(),
                    TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _saving ? null : _submit, child: Text(_saving ? 'Saving…' : 'Save')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // validators
  String? _req(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  String? _reqEmail(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    final ok = RegExp(r'^\S+@\S+\.\S+$').hasMatch(v.trim());
    return ok ? null : 'Invalid email';
  }

  // fields
  Widget _fText(String label, TextEditingController c, String? Function(String?)? validator) =>
      TextFormField(controller: c, validator: validator, decoration: InputDecoration(labelText: label));
  Widget _fEmail(String label, TextEditingController c, String? Function(String?)? validator) =>
      TextFormField(controller: c, validator: validator, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: label));
  Widget _fPassword(String label, TextEditingController c, String? Function(String?)? validator) =>
      TextFormField(controller: c, validator: validator, obscureText: true, decoration: InputDecoration(labelText: label));
  Widget _fDropdown<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    String? Function(T?)? validator,
  }) {
    return DropdownButtonFormField<T>(
      value: value, items: items, onChanged: onChanged, isExpanded: true,
      decoration: InputDecoration(labelText: label), validator: validator,
    );
  }
}

// === Shared helpers (same as Add)
class _Section extends StatelessWidget {
  final String title; final Widget child;
  const _Section({required this.title, required this.child});
  @override
  Widget build(BuildContext context) {
    final headline = Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: _text);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: _border),
          boxShadow: const [BoxShadow(blurRadius: 6, color: Color(0x11000000), offset: Offset(0, 2))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: headline), const SizedBox(height: 10), child,
      ]),
    );
  }
}
class _TwoCol extends StatelessWidget {
  final List<List<Widget?>> rows; const _TwoCol({required this.rows});
  @override
  Widget build(BuildContext context) {
    const gH = 8.0, gV = 6.0;
    final children = <Widget>[];
    for (final r in rows) {
      children..add(Row(children: [
        Expanded(child: r[0] ?? const SizedBox()),
        const SizedBox(width: gH),
        Expanded(child: (r.length > 1 ? r[1] : null) ?? const SizedBox()),
      ]))..add(const SizedBox(height: gV));
    }
    if (children.isNotEmpty) children.removeLast();
    return Column(children: children);
  }
}
