import 'package:flutter/material.dart';
import 'package:change_user/teams/teams_api.dart';

// ===== CRM/WeightList UI tokens =====
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class UpdateAllLimitsDialog extends StatefulWidget {
  final List<User>? seedFrom;
  const UpdateAllLimitsDialog({super.key, this.seedFrom});

  @override
  State<UpdateAllLimitsDialog> createState() => _UpdateAllLimitsDialogState();
}

class _UpdateAllLimitsDialogState extends State<UpdateAllLimitsDialog> {
  final _api = UsersApi.I;

  final _vipCtrl = TextEditingController();
  final _poCtrl = TextEditingController();
  final _quotedCtrl = TextEditingController();
  final _prospectsCtrl = TextEditingController();

  bool _saving = false;

  @override
  void initState() { super.initState(); _seed(); }
  @override
  void dispose() { _vipCtrl.dispose(); _poCtrl.dispose(); _quotedCtrl.dispose(); _prospectsCtrl.dispose(); super.dispose(); }

  void _seed() {
    final u = widget.seedFrom ?? const <User>[];
    int _firstNonZero(Iterable<int> xs) => xs.firstWhere((v) => v != 0, orElse: () => (xs.isNotEmpty ? xs.first : 0));
    _vipCtrl.text = '${_firstNonZero(u.map((e)=> e.limits?.vipLimit ?? 0))}';
    _poCtrl.text = '${_firstNonZero(u.map((e)=> e.limits?.poLimit ?? 0))}';
    _quotedCtrl.text = '${_firstNonZero(u.map((e)=> e.limits?.quotedLimit ?? 0))}';
    _prospectsCtrl.text = '${_firstNonZero(u.map((e)=> e.limits?.prospectsLimit ?? 0))}';
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? const Color(0xFFFF4A5B) : _primary, behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _save() async {
    int? _i(String s) => int.tryParse(s.trim());
    final vip = _i(_vipCtrl.text), po = _i(_poCtrl.text), q = _i(_quotedCtrl.text), pr = _i(_prospectsCtrl.text);
    if ([vip,po,q,pr].any((e) => e==null)) {
      _snack('Enter valid numbers', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await _api.updateAllUsersLimits(vip: vip!, po: po!, quoted: q!, prospects: pr!);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _snack('Failed to update all limits', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ThemeData _theme(BuildContext context) {
    return Theme.of(context).copyWith(
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true, filled: true, fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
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
          constraints: const BoxConstraints(maxWidth: 560),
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
                  child: Text('Update All Limits', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                  child: _Section(
                    title: 'Set Defaults',
                    child: Column(
                      children: [
                        _num('VIP', _vipCtrl),
                        const SizedBox(height: 6),
                        _num('PO', _poCtrl),
                        const SizedBox(height: 6),
                        _num('Quoted', _quotedCtrl),
                        const SizedBox(height: 6),
                        _num('Prospects', _prospectsCtrl),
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
                    FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Saving…' : 'Save')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _num(String label, TextEditingController ctrl) => TextFormField(
    controller: ctrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: '$label Limit'),
  );
}

// Section card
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
