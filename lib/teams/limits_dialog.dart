import 'package:flutter/material.dart';
import 'package:change_user/teams/teams_api.dart';

// ===== CRM/WeightList UI tokens =====
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class LimitsDialog extends StatefulWidget {
  final User user;
  const LimitsDialog({super.key, required this.user});

  @override
  State<LimitsDialog> createState() => _LimitsDialogState();
}

class _LimitsDialogState extends State<LimitsDialog> {
  final _api = UsersApi.I;

  bool _loading = true;
  String? _error;

  final _vipCtrl = TextEditingController();
  final _poCtrl = TextEditingController();
  final _quotedCtrl = TextEditingController();
  final _prospectsCtrl = TextEditingController();

  int _vipLocked = 0, _poLocked = 0, _quotedLocked = 0, _prospectsLocked = 0;
  bool _saving = false;

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _vipCtrl.dispose(); _poCtrl.dispose(); _quotedCtrl.dispose(); _prospectsCtrl.dispose(); super.dispose(); }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? const Color(0xFFFF4A5B) : _primary, behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final lim = await _api.getUserLimits(widget.user.id);
      _vipCtrl.text = '${lim.vipLimit}';
      _poCtrl.text = '${lim.poLimit}';
      _quotedCtrl.text = '${lim.quotedLimit}';
      _prospectsCtrl.text = '${lim.prospectsLimit}';
      _vipLocked = lim.vipLocked; _poLocked = lim.poLocked; _quotedLocked = lim.quotedLocked; _prospectsLocked = lim.prospectsLocked;
    } catch (_) {
      _error = 'Failed to load limits';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
      await _api.updateUserLimits(userId: widget.user.id, vip: vip!, po: po!, quoted: q!, prospects: pr!);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _snack('Failed to update limits', error: true);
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
          constraints: const BoxConstraints(maxWidth: 640),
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
                child: Text('Limits • ${widget.user.fullName}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
              ),

              // Body
              Flexible(
                child: _loading
                    ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
                    : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                  child: (_error != null)
                      ? Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.red)))
                      : _Section(
                    title: 'Set Limits',
                    child: Column(
                      children: [
                        _row('VIP', _vipCtrl, _vipLocked),
                        const SizedBox(height: 6),
                        _row('PO', _poCtrl, _poLocked),
                        const SizedBox(height: 6),
                        _row('Quoted', _quotedCtrl, _quotedLocked),
                        const SizedBox(height: 6),
                        _row('Prospects', _prospectsCtrl, _prospectsLocked),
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

  Widget _row(String label, TextEditingController ctrl, int locked) {
    return Row(children: [
      Expanded(child: TextFormField(controller: ctrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: '$label Limit'))),
      const SizedBox(width: 8),
      SizedBox(
        width: 140,
        child: InputDecorator(
          decoration: const InputDecoration(labelText: 'Locked', isDense: true, border: OutlineInputBorder(borderSide: BorderSide(color: _border))),
          child: Text('$locked', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ),
    ]);
  }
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
