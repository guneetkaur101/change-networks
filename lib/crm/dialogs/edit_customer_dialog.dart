// lib/crm/dialogs/edit_customer_dialog.dart
import 'package:flutter/material.dart';
import 'package:country_picker/country_picker.dart' as cp;
import 'package:country_flags/country_flags.dart';

import '../crm_api.dart';

// === Design tokens (aligned with Add dialog / table page) ===
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class EditCustomerDialog extends StatefulWidget {
  final Customer customer;
  final List<AmUser> ams;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  const EditCustomerDialog({
    super.key,
    required this.customer,
    required this.ams,
    required this.onSubmit,
  });

  @override
  State<EditCustomerDialog> createState() => _EditCustomerDialogState();
}

class _EditCustomerDialogState extends State<EditCustomerDialog> {
  final _form = GlobalKey<FormState>();

  late final TextEditingController _fullName;
  late final TextEditingController _company;
  late final TextEditingController _email;
  late final TextEditingController _secondary;
  late final TextEditingController _mobile;
  late final TextEditingController _whatsapp;

  String? _amId;
  String _partnerType = 'Quoted';

  // country + dial + state/city
  String? _countryIso;
  String? _countryName;
  String? _dialCode;
  final _stateCtl = TextEditingController();
  final _cityCtl  = TextEditingController();

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final c = widget.customer;

    _fullName  = TextEditingController(text: c.fullName);
    _company   = TextEditingController(text: c.companyName);
    _email     = TextEditingController(text: c.email);
    _secondary = TextEditingController(text: c.secondaryEmail ?? '');
    _mobile    = TextEditingController(text: c.mobile ?? '');
    _whatsapp  = TextEditingController(text: c.whatsapp ?? '');

    _partnerType = c.partnerType.isNotEmpty ? c.partnerType : 'Quoted';

    _countryName = c.country;
    _countryIso  = c.countryIso2;
    _stateCtl.text = c.state ?? '';
    _cityCtl.text  = c.city  ?? '';

    // AM preselect: prefer by id, else match by name (case-insensitive)
    final byId = c.amId;
    if (byId != null && byId.isNotEmpty && widget.ams.any((a) => a.id == byId)) {
      _amId = byId;
    } else if ((c.amName ?? '').isNotEmpty) {
      final hit = widget.ams.where((a) => a.name.toLowerCase() == c.amName!.toLowerCase());
      if (hit.isNotEmpty) _amId = hit.first.id;
    }
  }

  @override
  void dispose() {
    _fullName.dispose();
    _company.dispose();
    _email.dispose();
    _secondary.dispose();
    _mobile.dispose();
    _whatsapp.dispose();
    _stateCtl.dispose();
    _cityCtl.dispose();
    super.dispose();
  }

  // ============== THEME (full-size inputs, small gaps) ==============
  ThemeData _theme(BuildContext context) {
    return Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(primary: _primary),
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

  // ======================== BUILD ========================
  @override
  Widget build(BuildContext context) {
    // partner type options: keep current if unknown
    final ptOptions = <String>{
      'PO','Quoted','Prospects','VIP','Other','Invalid','DNC', _partnerType
    }.toList();

    return Theme(
      data: _theme(context),
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header — same panel style as Add dialog
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: _panelBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: const Row(
                  children: [
                    Text('Edit Customer',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
                  ],
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                  child: Form(
                    key: _form,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final wide = c.maxWidth >= 720; // 2-col on wide, single on narrow
                        const gH = 8.0; // tiny horizontal gap
                        const gV = 6.0; // tiny vertical gap

                        return Column(
                          children: [
                            // ---- Basic Details ----
                            _Section(
                              title: 'Basic Details',
                              child: _TwoCol(
                                wide: wide, gapH: gH, gapV: gV,
                                rows: const [
                                  // Row 1: Full Name | Email
                                  [
                                    _Field(type: _FieldType.text,  label: 'Full Name'),
                                    _Field(type: _FieldType.email, label: 'Email'),
                                  ],
                                  // Row 2: Company Name | (empty)
                                  [
                                    _Field(type: _FieldType.text, label: 'Company Name'),
                                    null,
                                  ],
                                ],
                                controllers: {
                                  'Full Name': _fullName,
                                  'Email': _email,
                                  'Company Name': _company,
                                },
                                validators: {
                                  'Full Name': _req,
                                  'Email': _emailReq,
                                  'Company Name': _req,
                                },
                              ),
                            ),

                            const SizedBox(height: 10),

                            // ---- Assignments & Status ----
                            _Section(
                              title: 'Assignments & Status',
                              child: _TwoCol(
                                wide: wide, gapH: gH, gapV: gV,
                                rows: const [
                                  [
                                    _Field(type: _FieldType.dropdownAm, label: 'Select AM'),
                                    _Field(type: _FieldType.dropdownPartner, label: 'Partner Type'),
                                  ],
                                ],
                                controllers: const {},
                                validators: const {},
                                ams: widget.ams,
                                amValue: _amId,
                                onAmChanged: (v) => setState(() => _amId = v),
                                partnerTypeValue: _partnerType,
                                partnerTypeOptions: ptOptions,
                                onPartnerTypeChanged: (v) => setState(() => _partnerType = v ?? _partnerType),
                              ),
                            ),

                            const SizedBox(height: 10),

                            // ---- Contact ----
                            _Section(
                              title: 'Contact',
                              child: _TwoCol(
                                wide: wide, gapH: gH, gapV: gV,
                                rows: const [
                                  // Row 1: Secondary Email | Mobile
                                  [
                                    _Field(type: _FieldType.text,  label: 'Secondary Email'),
                                    _Field(type: _FieldType.phone, label: 'Mobile'),
                                  ],
                                  // Row 2: WhatsApp | (empty)
                                  [
                                    _Field(type: _FieldType.phone, label: 'WhatsApp'),
                                    null,
                                  ],
                                ],
                                controllers: {
                                  'Secondary Email': _secondary,
                                  'Mobile': _mobile,
                                  'WhatsApp': _whatsapp,
                                },
                                validators: const {},
                                countryData: _CountryBundle(
                                  iso: _countryIso,
                                  name: _countryName,
                                  dial: _dialCode,
                                  onPick: _pickCountry,
                                ),
                              ),
                            ),

                            const SizedBox(height: 10),

                            // ---- Location ----
                            _Section(
                              title: 'Location',
                              child: _TwoCol(
                                wide: wide, gapH: gH, gapV: gV,
                                rows: const [
                                  // Row 1: Country | State
                                  [
                                    _Field(type: _FieldType.country, label: 'Select a country'),
                                    _Field(type: _FieldType.text,    label: 'State / Province'),
                                  ],
                                  // Row 2: City | (empty)
                                  [
                                    _Field(type: _FieldType.text, label: 'City'),
                                    null,
                                  ],
                                ],
                                controllers: {
                                  'State / Province': _stateCtl,
                                  'City': _cityCtl,
                                },
                                validators: const {},
                                countryData: _CountryBundle(
                                  iso: _countryIso,
                                  name: _countryName,
                                  dial: _dialCode,
                                  onPick: _pickCountry,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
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
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _saving ? null : _onSave,
                      child: _saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Save'),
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

  // ======================== ACTIONS ========================
  Future<void> _onSave() async {
    if (!_form.currentState!.validate()) return;
    if (_amId == null || _amId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an AM')),
      );
      return;
    }
    setState(() => _saving = true);

    final payload = <String, dynamic>{
      "id": widget.customer.id,
      "email": _email.text.trim(),
      "fullName": _fullName.text.trim(),
      "companyName": _company.text.trim(),
      "partnerType": _partnerType,
      "amId": _amId!,
      if (_secondary.text.trim().isNotEmpty) "secondaryEmail": _secondary.text.trim(),
      if (_mobile.text.trim().isNotEmpty) "mobile": _mobile.text.trim(),
      if (_whatsapp.text.trim().isNotEmpty) "whatsapp": _whatsapp.text.trim(),
      if (_countryName != null) "country": _countryName,
      if (_stateCtl.text.trim().isNotEmpty) "state": _stateCtl.text.trim(),
      if (_cityCtl.text.trim().isNotEmpty) "city": _cityCtl.text.trim(),
      if (_countryIso != null) "countryIso2": _countryIso,
    };

    try {
      await widget.onSubmit(payload); // parent will close dialog + toast on success
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ===== country picker trigger =====
  void _pickCountry(cp.Country c) {
    setState(() {
      _countryIso  = c.countryCode;
      _countryName = c.name;
      _dialCode    = c.phoneCode;

      final dial = '+${_dialCode!}';
      _mobile.text   = _applyDial(_mobile.text, dial);
      _whatsapp.text = _applyDial(_whatsapp.text, dial);
    });
  }

  String _applyDial(String current, String dial) {
    final t = current.trim();
    if (t.isEmpty) return '$dial ';
    final replaced = t.replaceFirst(RegExp(r'^\+\d+'), dial);
    if (!replaced.startsWith(dial)) return '$dial $replaced';
    return replaced;
  }

  // ===== validators =====
  static String? _req(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  static String? _emailReq(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    final ok = RegExp(r'^\S+@\S+\.\S+$').hasMatch(v.trim());
    return ok ? null : 'Invalid email';
  }
}

// ======================= Shared UI Bits (match Add dialog) =======================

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
        boxShadow: const [
          BoxShadow(blurRadius: 6, spreadRadius: 0, color: Color(0x11000000), offset: Offset(0, 2))
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: headline),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

// Two-column layout helper (full-size inputs, tiny gaps)
class _TwoCol extends StatelessWidget {
  final bool wide;
  final double gapH;
  final double gapV;
  final List<List<_Field?>> rows;
  final Map<String, TextEditingController> controllers;
  final Map<String, String? Function(String?)> validators;

  // AM handling
  final List<AmUser>? ams;
  final String? amValue;
  final ValueChanged<String?>? onAmChanged;

  // Partner type handling
  final String? partnerTypeValue;
  final List<String>? partnerTypeOptions;
  final ValueChanged<String?>? onPartnerTypeChanged;

  // Country handling
  final _CountryBundle? countryData;

  const _TwoCol({
    required this.wide,
    required this.gapH,
    required this.gapV,
    required this.rows,
    required this.controllers,
    required this.validators,
    this.ams,
    this.amValue,
    this.onAmChanged,
    this.partnerTypeValue,
    this.partnerTypeOptions,
    this.onPartnerTypeChanged,
    this.countryData,
  });

  @override
  Widget build(BuildContext context) {
    final column = <Widget>[];
    for (final r in rows) {
      if (!wide) {
        for (int i = 0; i < r.length; i++) {
          final f = r[i];
          if (f == null) continue;
          column.add(_buildField(context, f));
          if (i != r.length - 1) column.add(SizedBox(height: gapV));
        }
        column.add(SizedBox(height: gapV));
      } else {
        column.add(Row(
          children: [
            Expanded(child: _buildField(context, r[0]!)),
            SizedBox(width: gapH),
            Expanded(child: r.length > 1 && r[1] != null ? _buildField(context, r[1]!) : const SizedBox()),
          ],
        ));
        column.add(SizedBox(height: gapV));
      }
    }
    if (column.isNotEmpty) column.removeLast();
    return Column(children: column);
  }

  Widget _buildField(BuildContext context, _Field f) {
    switch (f.type) {
      case _FieldType.text:
        return TextFormField(
          controller: controllers[f.label],
          validator: validators[f.label],
          decoration: InputDecoration(labelText: f.label),
        );
      case _FieldType.email:
        return TextFormField(
          controller: controllers[f.label],
          validator: validators[f.label],
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: f.label),
        );
      case _FieldType.phone:
        return TextFormField(
          controller: controllers[f.label],
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(
            labelText: f.label,
            prefixText: (countryData?.dial != null) ? '+${countryData!.dial} ' : null,
          ),
          onTap: () {
            final ctl = controllers[f.label]!;
            if (ctl.text.trim().isEmpty && countryData?.dial != null) {
              final dial = '+${countryData!.dial} ';
              ctl.text = dial;
              ctl.selection = TextSelection.fromPosition(TextPosition(offset: ctl.text.length));
            }
          },
        );
      case _FieldType.dropdownAm:
        return DropdownButtonFormField<String>(
          value: amValue,
          isExpanded: true,
          items: (ams ?? []).map((a) => DropdownMenuItem(value: a.id, child: Text(a.name))).toList(),
          onChanged: onAmChanged,
          decoration: const InputDecoration(labelText: 'Select AM'),
          validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
        );
      case _FieldType.dropdownPartner:
        final opts = (partnerTypeOptions ?? const []);
        return DropdownButtonFormField<String>(
          value: opts.contains(partnerTypeValue) ? partnerTypeValue : null,
          isExpanded: true,
          items: opts.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: onPartnerTypeChanged,
          decoration: const InputDecoration(labelText: 'Partner Type'),
        );
      case _FieldType.country:
        final d = const InputDecoration(labelText: 'Select a country');
        final iso = countryData?.iso;
        final name = countryData?.name;
        final dial = countryData?.dial;

        return InkWell(
          onTap: () {
            cp.showCountryPicker(
              context: context,
              showPhoneCode: true,
              countryListTheme: const cp.CountryListThemeData(
                inputDecoration: InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search country',
                  border: OutlineInputBorder(),
                ),
              ),
              onSelect: (c) => countryData?.onPick?.call(c),
            );
          },
          child: InputDecorator(
            decoration: d,
            child: (iso == null)
                ? const Text(' ')
                : Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: CountryFlag.fromCountryCode(iso, height: 18, width: 26),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$name  (+$dial)',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _text),
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down),
              ],
            ),
          ),
        );
    }
  }
}

// === field meta ===
enum _FieldType { text, email, phone, dropdownAm, dropdownPartner, country }

class _Field {
  final _FieldType type;
  final String label;
  const _Field({required this.type, required this.label});
}

class _CountryBundle {
  final String? iso;
  final String? name;
  final String? dial;
  final void Function(cp.Country)? onPick;
  const _CountryBundle({this.iso, this.name, this.dial, this.onPick});
}
