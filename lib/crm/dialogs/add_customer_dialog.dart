// lib/crm/dialogs/add_customer_dialog.dart
import 'package:flutter/material.dart';
import 'package:country_picker/country_picker.dart' as cp;
import 'package:country_flags/country_flags.dart';

import '../crm_api.dart';

// === Design tokens (aligned with table page) ===
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);
const _panelBg  = Color(0xFFF3F6FC);

class AddCustomerDialog extends StatefulWidget {
  final List<AmUser> ams;
  final VoidCallback onPickFile;
  final Future<void> Function(Map<String, dynamic> payload) onSubmitForm;
  const AddCustomerDialog({
    super.key,
    required this.ams,
    required this.onPickFile,
    required this.onSubmitForm,
  });

  @override
  State<AddCustomerDialog> createState() => _AddCustomerDialogState();
}

class _AddCustomerDialogState extends State<AddCustomerDialog> {
  bool uploadMode = true;

  final _form = GlobalKey<FormState>();
  final _fullName = TextEditingController();
  final _company  = TextEditingController();
  final _email    = TextEditingController();
  final _secondary= TextEditingController();
  final _mobile   = TextEditingController();
  final _whatsapp = TextEditingController();

  String? _amId;

  // country + dial + state/city
  String? _countryIso;
  String? _countryName;
  String? _dialCode;
  final _stateCtl = TextEditingController();
  final _cityCtl  = TextEditingController();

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

  String _applyDial(String current, String dial) {
    final t = current.trim();
    if (t.isEmpty) return '$dial ';
    final replaced = t.replaceFirst(RegExp(r'^\+\d+'), dial);
    if (!replaced.startsWith(dial)) return '$dial $replaced';
    return replaced;
  }

  // ======== THEME (full-size inputs, tighter gaps between fields) ========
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12), // keep size as before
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

  @override
  Widget build(BuildContext context) {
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
              // Header — same panel style as table
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: _panelBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: Row(
                  children: const [
                    Text('Add / Upload Customers',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
                  ],
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Segmented(
                        values: const [true, false],
                        labels: const ['Upload File', 'Fill Form'],
                        selected: uploadMode,
                        onChanged: (v) => setState(() => uploadMode = v),
                      ),
                      const SizedBox(height: 12),
                      if (uploadMode) _uploadView() else _formView(),
                    ],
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
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        if (uploadMode) {
                          widget.onPickFile();
                          return;
                        }
                        if (!_form.currentState!.validate()) return;
                        if (_amId == null || _amId!.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please select an AM')),
                          );
                          return;
                        }
                        final payload = <String, dynamic>{
                          "email": _email.text.trim(),
                          "fullName": _fullName.text.trim(),
                          "companyName": _company.text.trim(),
                          "amId": _amId!,
                          // Always 'active' is set in API layer
                          if (_secondary.text.trim().isNotEmpty) "secondaryEmail": _secondary.text.trim(),
                          if (_mobile.text.trim().isNotEmpty) "mobile": _mobile.text.trim(),
                          if (_whatsapp.text.trim().isNotEmpty) "whatsapp": _whatsapp.text.trim(),
                          if (_countryName != null) "country": _countryName,
                          if (_stateCtl.text.trim().isNotEmpty) "state": _stateCtl.text.trim(),
                          if (_cityCtl.text.trim().isNotEmpty) "city": _cityCtl.text.trim(),
                          if (_countryIso != null) "countryIso2": _countryIso,
                        };
                        await widget.onSubmitForm(payload);
                      },
                      child: Text(uploadMode ? 'Submit' : 'Save'),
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

  // ===== Upload tab =====
  Widget _uploadView() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFE),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 18, color: _text),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Accepted formats: .xlsx, .csv  •  Use the provided Sample/Reference layout from the menu.',
              style: TextStyle(fontSize: 13, color: _text),
            ),
          ),
          OutlinedButton.icon(
            onPressed: widget.onPickFile,
            icon: const Icon(Icons.upload_file, size: 18),
            label: const Text('Choose file'),
          ),
        ],
      ),
    );
  }

  // ===== Form tab — separate cards + very small gaps between adjacent fields =====
  Widget _formView() {
    return Form(
      key: _form,
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 720; // 2-col on wide, single on narrow
          const gH = 8.0; // gap between fields horizontally (very small)
          const gV = 6.0; // gap between rows vertically (very small)

          return Column(
            children: [
              // ---- Basic Details ----
              _Section(
                title: 'Basic Details',
                child: _TwoCol(
                  wide: wide,
                  gapH: gH,
                  gapV: gV,
                  children: const [],
                  rows: [
                    // Row 1: Full Name | Email
                    [
                      _Field(type: _FieldType.text, label: 'Full Name'),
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

              // ---- Assignments ----
              _Section(
                title: 'Assignments',
                child: _TwoCol(
                  wide: wide,
                  gapH: gH,
                  gapV: gV,
                  rows: [
                    [
                      _Field(
                        type: _FieldType.dropdownAm,
                        label: 'Select AM',
                      ),
                      null,
                    ],
                  ],
                  controllers: const {},
                  validators: const {},
                  ams: widget.ams,
                  onAmChanged: (v) => setState(() => _amId = v),
                  amValue: _amId,
                ),
              ),

              const SizedBox(height: 10),

              // ---- Contact ----
              _Section(
                title: 'Contact',
                child: _TwoCol(
                  wide: wide,
                  gapH: gH,
                  gapV: gV,
                  rows: [
                    // Row 1: Secondary Email | Mobile
                    [
                      _Field(type: _FieldType.text, label: 'Secondary Email'),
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
                ),
              ),

              const SizedBox(height: 10),

              // ---- Location ----
              _Section(
                title: 'Location',
                child: _TwoCol(
                  wide: wide,
                  gapH: gH,
                  gapV: gV,
                  rows: [
                    // Row 1: Country | State
                    [
                      _Field(type: _FieldType.country, label: 'Select a country'),
                      _Field(type: _FieldType.text, label: 'State / Province'),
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
    );
  }

  // ==== country picker trigger ====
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

  // ==== validators ====
  String? _req(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  String? _emailReq(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    final ok = RegExp(r'^\S+@\S+\.\S+$').hasMatch(v.trim());
    return ok ? null : 'Invalid email';
  }
}

// === Section (flat card) ===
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

// === Two-column layout helper (keeps inputs full size, tiny gaps) ===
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
    this.countryData,
    List<Widget> children = const [],
  });

  @override
  Widget build(BuildContext context) {
    final column = <Widget>[];
    for (final r in rows) {
      if (!wide) {
        // stack vertically (small gapV)
        for (int i = 0; i < r.length; i++) {
          final f = r[i];
          if (f == null) continue;
          column.add(_buildField(context, f));
          if (i != r.length - 1) column.add(SizedBox(height: gapV));
        }
        column.add(SizedBox(height: gapV));
      } else {
        // two columns (tiny gap between)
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
    if (column.isNotEmpty) column.removeLast(); // remove trailing gap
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
      // phone fields use dial code if available (handled by dialog)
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
enum _FieldType { text, email, phone, dropdownAm, country }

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

// === Segmented toggle (chips style) ===
class _Segmented extends StatelessWidget {
  final List<bool> values;
  final List<String> labels;
  final bool selected;
  final ValueChanged<bool> onChanged;
  const _Segmented({
    required this.values,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      children: List.generate(values.length, (i) {
        final isSel = (values[i] == selected);
        return ChoiceChip(
          label: Text(labels[i]),
          selected: isSel,
          onSelected: (_) => onChanged(values[i]),
          selectedColor: _primary,
          labelStyle: TextStyle(
            color: isSel ? Colors.white : Colors.black87,
            fontWeight: FontWeight.w600,
          ),
          backgroundColor: const Color(0xFFE9ECF3),
        );
      }),
    );
  }
}
