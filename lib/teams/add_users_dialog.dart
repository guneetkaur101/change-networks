import 'package:flutter/material.dart';
import 'package:change_user/teams/teams_api.dart';

// ===== CRM/WeightList UI tokens =====
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class AddUserDialog extends StatefulWidget {
  final List<Department>? departments;
  const AddUserDialog({super.key, this.departments});

  @override
  State<AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<AddUserDialog> {
  final _api = UsersApi.I;
  final _form = GlobalKey<FormState>();

  bool _loadingDepts = true;
  List<Department> _depts = const [];

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _whatsapp = TextEditingController();
  final _mobile = TextEditingController();
  final _designation = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  String? _deptId;
  String? _role = 'employee';
  bool _saving = false;

  @override
  void initState() { super.initState(); _loadDepts(); }

  @override
  void dispose() {
    _name.dispose(); _email.dispose(); _whatsapp.dispose(); _mobile.dispose();
    _designation.dispose(); _password.dispose(); _confirm.dispose();
    super.dispose();
  }

  Future<void> _loadDepts() async {
    if (widget.departments != null && widget.departments!.isNotEmpty) {
      setState(() { _depts = widget.departments!; _loadingDepts = false; });
      return;
    }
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
    if (_deptId == null || _deptId!.isEmpty) {
      _snack('Please select a department', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await _api.addUser(
        fullName: _name.text.trim(),
        email: _email.text.trim(),
        whatsapp: _whatsapp.text.trim().isEmpty ? null : _whatsapp.text.trim(),
        mobile: _mobile.text.trim().isEmpty ? null : _mobile.text.trim(),
        departmentId: _deptId!, // API wants ID
        designation: _designation.text.trim(),
        role: _role!,           // employee | manager | subAdmin
        password: _password.text,
        confirmPassword: _confirm.text,
      );

      _snack('User added successfully');
      await Future.delayed(const Duration(milliseconds: 120));
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _snack('Failed to add user', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ThemeData _theme(BuildContext context) {
    return Theme.of(context).copyWith(
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
        labelStyle: const TextStyle(color: _muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        prefixIconColor: _muted,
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
          backgroundColor: _primary, foregroundColor: Colors.white,
          elevation: 0, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
              // Header (CRM style)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: _panelBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Add User', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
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
                          child: _TwoCol(
                            rows: [
                              [_fText('Full Name', _name, _req), _fEmail('Email', _email, _reqEmail)],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Contact',
                          child: _TwoCol(
                            rows: [
                              [_fText('WhatsApp #', _whatsapp, null), _fText('Mobile #', _mobile, null)],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Organization',
                          child: _TwoCol(
                            rows: [
                              [
                                _fDropdown<String>(
                                  label: 'Department',
                                  value: _deptId,
                                  items: _depts.map((d) => DropdownMenuItem(value: d.id, child: Text(d.name))).toList(),
                                  onChanged: (v) => setState(() => _deptId = v),
                                  validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
                                ),
                                _fDropdown<String>(
                                  label: 'User Type',
                                  value: _role,
                                  items: const [
                                    DropdownMenuItem(value: 'employee', child: Text('employee')),
                                    DropdownMenuItem(value: 'manager',  child: Text('manager')),
                                    DropdownMenuItem(value: 'subAdmin', child: Text('subAdmin')),
                                  ],
                                  onChanged: (v) => setState(() => _role = v),
                                  validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
                                ),
                              ],
                              [_fText('Designation', _designation, _req), null],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _Section(
                          title: 'Security',
                          child: _TwoCol(
                            rows: [
                              [_fPassword('Password', _password, _req), _fPassword('Confirm Password', _confirm, _confirmPass)],
                            ],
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
                    const Spacer(),
                    TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _saving ? null : _submit,
                      child: Text(_saving ? 'Submitting…' : 'Submit'),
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

  // --- validators
  String? _req(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  String? _reqEmail(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    final ok = RegExp(r'^\S+@\S+\.\S+$').hasMatch(v.trim());
    return ok ? null : 'Invalid email';
  }
  String? _confirmPass(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    if (v != _password.text) return 'Passwords do not match';
    return null;
  }

  // --- field builders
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
      value: value,
      items: items,
      onChanged: onChanged,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      validator: validator,
    );
  }
}

// === Section flat card (CRM style)
class _Section extends StatelessWidget {
  final String title;
  final Widget child;
  const _Section({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final headline = Theme.of(context).textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      color: _text,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
        boxShadow: const [BoxShadow(blurRadius: 6, color: Color(0x11000000), offset: Offset(0, 2))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: headline),
        const SizedBox(height: 10),
        child,
      ]),
    );
  }
}

// === Two-col helper with tiny gaps
class _TwoCol extends StatelessWidget {
  final List<List<Widget?>> rows; // each row = [left, right?]
  const _TwoCol({required this.rows});

  @override
  Widget build(BuildContext context) {
    const gH = 8.0; // tiny horizontal gap
    const gV = 6.0; // tiny vertical gap

    final content = <Widget>[];
    for (final r in rows) {
      content.add(Row(
        children: [
          Expanded(child: r[0] ?? const SizedBox()),
          const SizedBox(width: gH),
          Expanded(child: (r.length > 1 ? r[1] : null) ?? const SizedBox()),
        ],
      ));
      content.add(const SizedBox(height: gV));
    }
    if (content.isNotEmpty) content.removeLast();
    return Column(children: content);
  }
}
