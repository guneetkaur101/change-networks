import 'dart:convert';
import 'dart:typed_data';
import 'package:change_user/Weight%20list/wl_api.dart';
import 'package:collection/collection.dart';
import 'package:excel/excel.dart'
    show Excel, Sheet, TextCellValue, IntCellValue, DoubleCellValue, CellValue;
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import 'Weight_model.dart';


num _lbsFromKg(num kg) => kg * 2.20462;
CellValue _cText(String s) => TextCellValue(s);
CellValue _cNum(num n) => n is int ? IntCellValue(n) : DoubleCellValue(n.toDouble());

enum _BulkState { idle, parsing, parsed, uploading, done }

// --- CSV helpers ---
List<String> _splitCsvLine(String line) {
  final out = <String>[];
  final b = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        b.write('"'); i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (ch == ',' && !inQuotes) {
      out.add(b.toString()); b.clear();
    } else {
      b.write(ch);
    }
  }
  out.add(b.toString());
  return out;
}

String _utf8(Uint8List bytes) {
  var s = utf8.decode(bytes, allowMalformed: true);
  if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) s = s.substring(1); // drop BOM
  return s;
}

List<Map<String, String>> _parseCsvToRows(String csvText) {
  final lines = csvText.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return [];
  int headerIdx = 0;
  for (int i = 0; i < lines.length; i++) {
    final cols = _splitCsvLine(lines[i]).map((c) => c.trim().toLowerCase()).toList();
    if (cols.length >= 2 &&
        cols.any((c) => c.contains('model')) &&
        (cols.any((c) => c.contains('weight') && c.contains('kg')) || cols.any((c) => c.contains('dimension')))) {
      headerIdx = i; break;
    }
  }

  final header = _splitCsvLine(lines[headerIdx]).map((c) => c.trim()).toList();
  int idxOf(bool Function(String) test) {
    for (int i = 0; i < header.length; i++) {
      if (test(header[i].toLowerCase())) return i;
    }
    return -1;
  }

  final cModel = idxOf((t) => t.contains('model'));
  final cKg    = idxOf((t) => t.contains('weight') && t.contains('kg'));
  final cDim   = idxOf((t) => t.contains('dimension') || t == 'dim');
  if ([cModel, cKg, cDim].any((i) => i < 0)) return [];

  final rows = <Map<String,String>>[];
  for (int i = headerIdx + 1; i < lines.length; i++) {
    final cols = _splitCsvLine(lines[i]);
    String at(int k) => k >= 0 && k < cols.length ? cols[k].trim() : '';
    final model = at(cModel), kg = at(cKg), dim = at(cDim);
    if (model.isEmpty && kg.isEmpty && dim.isEmpty) continue;
    rows.add({'model': model, 'kg': kg, 'dim': dim});
  }
  return rows;
}

class AddEditDialog extends StatefulWidget {
  final WLApiService api;
  final WeightItem? editItem;
  const AddEditDialog({super.key, required this.api, this.editItem});

  @override
  State<AddEditDialog> createState() => _AddEditDialogState();
}

class _AddEditDialogState extends State<AddEditDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(
    length: 2, vsync: this, initialIndex: widget.editItem == null ? 0 : 1,
  );

  final _model = TextEditingController();
  final _kg = TextEditingController();
  final _dim = TextEditingController();

  String _error = '';
  bool _busy = false;

  _BulkState _bulkState = _BulkState.idle;
  int _total = 0, _uploaded = 0, _ok = 0, _fail = 0;
  List<Map<String, String>> _rows = [];
  final List<String> _errors = [];
  bool _cancel = false;
  String _pickedFileName = '';

  @override
  void initState() {
    super.initState();
    if (widget.editItem != null) {
      _model.text = widget.editItem!.modelNo;
      _kg.text = widget.editItem!.weightKg.toString();
      _dim.text = widget.editItem!.dimensionCm;
    }
  }

  Future<void> _downloadSample() async {
    final excel = Excel.createExcel();
    final sheet = excel['Sheet1'];
    sheet.appendRow([_cText('Model No'), _cText('Weight Kg'), _cText('Dimension')]);
    sheet.appendRow([_cText('WS-C3750X-24T-L'), _cNum(10), _cText('54x50x12')]);
    sheet.appendRow([_cText('WS-C2960S-48LPS-L'), _cNum(8), _cText('50x49x16')]);
    sheet.appendRow([_cText('SFP-10G-SR'), _cNum(0.05), _cText('14x13x5')]);
    final bytes = excel.encode();
    if (bytes == null) return;
    await FileSaver.instance.saveFile(
      name: 'Sample', bytes: Uint8List.fromList(bytes), ext: 'xlsx', mimeType: MimeType.microsoftExcel,
    );
  }

  Future<void> _submitForm() async {
    setState(() { _busy = true; _error = ''; });
    try {
      final kg = num.tryParse(_kg.text.trim()) ?? 0;
      final lbs = _lbsFromKg(kg);
      if (widget.editItem == null) {
        await widget.api.addWeight(
          modelNo: _model.text.trim(),
          dimensionCm: _dim.text.trim(),
          weightKg: kg,
          weightLbs: lbs,
        );
        if (!mounted) return;
        Navigator.pop(context, 'added');
      } else {
        await widget.api.updateWeight(
          id: widget.editItem!.id,
          modelNo: _model.text.trim(),
          dimensionCm: _dim.text.trim(),
          weightKg: kg,
          weightLbs: lbs,
        );
        if (!mounted) return;
        Navigator.pop(context, 'updated');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _busy = false);
    }
  }

  Sheet? _pickNonEmptySheet(Excel excel) {
    if (excel.tables.containsKey('Sheet1')) return excel.tables['Sheet1'];
    for (final name in excel.tables.keys) {
      final s = excel.tables[name];
      if (s == null) continue;
      final hasAny = s.rows.any((r) => r.any((c) => (c?.value?.toString().trim().isNotEmpty ?? false)));
      if (hasAny) return s;
    }
    return null;
  }

  int _findHeaderRowIndex(Sheet sheet) {
    for (var i = 0; i < sheet.rows.length; i++) {
      final texts = sheet.rows[i]
          .map((c) => (c?.value?.toString() ?? '').trim().toLowerCase()).toList();
      final hasModel = texts.any((t) => t.contains('model'));
      final hasWeightKg = texts.any((t) => t.contains('weight') && t.contains('kg'));
      final hasDim = texts.any((t) => t.contains('dimension') || t == 'dim');
      if ((hasModel && hasWeightKg) || (hasModel && hasDim)) return i;
    }
    for (var i = 0; i < sheet.rows.length; i++) {
      final anyVal = sheet.rows[i].any((c) => (c?.value?.toString().trim().isNotEmpty ?? false));
      if (anyVal) return i;
    }
    return -1;
  }

  Future<void> _chooseFileAndParse() async {
    setState(() {
      _error = '';
      _bulkState = _BulkState.parsing;
      _rows.clear(); _errors.clear();
      _uploaded = _ok = _fail = _total = 0;
      _cancel = false; _pickedFileName = '';
    });

    final result = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['xlsx', 'xlsm', 'xls', 'csv'], withData: true);
    if (result == null) { setState(() => _bulkState = _BulkState.idle); return; }

    final file = result.files.first;
    _pickedFileName = file.name;
    final bytes = file.bytes;
    if (bytes == null) {
      setState(() { _error = 'Could not read file bytes.'; _bulkState = _BulkState.idle; });
      return;
    }

    try {
      // Try Excel first
      final excel = Excel.decodeBytes(bytes);
      if (excel.tables.isEmpty) throw Exception('No worksheets with data found.');
      final sheet = _pickNonEmptySheet(excel);
      if (sheet == null || sheet.rows.isEmpty) throw Exception('Worksheet appears empty.');

      final headerIndex = _findHeaderRowIndex(sheet);
      if (headerIndex < 0) throw Exception('Could not locate a header row.');

      final header = sheet.rows[headerIndex]
          .map((c) => (c?.value?.toString() ?? '').trim().toLowerCase()).toList();

      int idxOf(bool Function(String) match) {
        for (int i = 0; i < header.length; i++) {
          if (match(header[i])) return i;
        }
        return -1;
      }

      final cModel = idxOf((t) => t.contains('model'));
      final cKg    = idxOf((t) => t.contains('weight') && t.contains('kg'));
      final cDim   = idxOf((t) => t.contains('dimension') || t == 'dim');
      if ([cModel, cKg, cDim].any((i) => i < 0)) {
        throw Exception('Header row invalid. Need: Model No | Weight Kg | Dimension');
      }

      final dataRows = sheet.rows.skip(headerIndex + 1).where(
            (r) => r.any((c) => (c?.value?.toString().trim().isNotEmpty ?? false)),
      );

      _rows = dataRows.map((r) {
        final model = (r.elementAtOrNull(cModel)?.value ?? '').toString().trim();
        final kgStr = (r.elementAtOrNull(cKg)?.value ?? '').toString().trim();
        final dim   = (r.elementAtOrNull(cDim)?.value ?? '').toString().trim();
        return {'model': model, 'kg': kgStr, 'dim': dim};
      }).where((m) => m['model']!.isNotEmpty || m['kg']!.isNotEmpty || m['dim']!.isNotEmpty).toList();

      setState(() { _total = _rows.length; _bulkState = _BulkState.parsed; });
    } catch (e) {
      // Fallback: try CSV
      try {
        final text = _utf8(bytes);
        final csvRows = _parseCsvToRows(text);
        if (csvRows.isEmpty) throw Exception('Couldn’t parse as CSV either.');
        setState(() {
          _rows = csvRows; _total = _rows.length; _bulkState = _BulkState.parsed; _error = '';
        });
      } catch (e2) {
        setState(() {
          _error = 'Failed to parse "${_pickedFileName.isEmpty ? 'file' : _pickedFileName}": ${e.toString()}';
          _bulkState = _BulkState.idle;
        });
      }
    }
  }

  Future<void> _startUpload() async {
    if (_rows.isEmpty) return;
    setState(() { _bulkState = _BulkState.uploading; _uploaded = _ok = _fail = 0; _errors.clear(); _cancel = false; });

    for (final r in _rows) {
      if (_cancel) break;

      final model = (r['model'] ?? '').trim();
      final kgStr = (r['kg'] ?? '').trim();
      final dim   = (r['dim'] ?? '').trim();
      final kg = num.tryParse(kgStr) ?? 0;
      final lbs = _lbsFromKg(kg);

      try {
        if (model.isEmpty || kgStr.isEmpty) throw Exception('Missing "Model No" or "Weight Kg"');
        await widget.api.addWeight(modelNo: model, dimensionCm: dim, weightKg: kg, weightLbs: lbs);
        _ok++;
      } catch (e) {
        _fail++; _errors.add('${model.isEmpty ? '(no model)' : model} — ${e.toString()}');
      } finally {
        _uploaded++;
        if (mounted) {
          setState(() {});
          await Future.delayed(const Duration(milliseconds: 12));
        }
      }
    }

    setState(() => _bulkState = _BulkState.done);
    if (mounted && _fail == 0 && !_cancel) Navigator.pop(context, 'added');
  }

  // ---------- UI sections ----------
  Widget _uploadSection() {
    switch (_bulkState) {
      case _BulkState.idle:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              const Text('Sample.xlsx', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              IconButton(tooltip: 'Download sample.xlsx', onPressed: _downloadSample, icon: const Icon(Icons.cloud_download_outlined)),
            ]),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _chooseFileAndParse, icon: const Icon(Icons.upload), label: const Text('Choose Excel/CSV')),
            const SizedBox(height: 8),
            const Text('Expected headers: Model No | Weight Kg | Dimension (e.g., 54x50x12)'),
            const SizedBox(height: 6),
            const Text('Tip: If an .xlsx fails, save/export as CSV and upload again.', style: TextStyle(fontSize: 12)),
          ],
        );

      case _BulkState.parsing:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
            const SizedBox(height: 10),
            Text('Parsing ${_pickedFileName.isEmpty ? 'file' : _pickedFileName} …'),
          ],
        );

      case _BulkState.parsed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Parsed $_total row(s). Ready to upload.'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilledButton.icon(onPressed: _startUpload, icon: const Icon(Icons.cloud_upload), label: const Text('Start Upload')),
              OutlinedButton.icon(onPressed: () => setState(() => _bulkState = _BulkState.idle),
                  icon: const Icon(Icons.restart_alt), label: const Text('Choose Another File')),
            ]),
          ],
        );

      case _BulkState.uploading:
        final progress = _total == 0 ? null : _uploaded / _total;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 8),
            Text('Uploading $_uploaded / $_total • OK: $_ok • Failed: $_fail'),
            const SizedBox(height: 8),
            TextButton.icon(onPressed: () => setState(() => _cancel = true), icon: const Icon(Icons.close), label: const Text('Cancel')),
          ],
        );

      case _BulkState.done:
        if (_fail == 0) return const Text('Upload complete.');
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Finished: $_ok succeeded, $_fail failed.'),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.red.withOpacity(.06), border: Border.all(color: Colors.red.withOpacity(.2)), borderRadius: BorderRadius.circular(8)),
              constraints: const BoxConstraints(maxHeight: 160),
              child: Scrollbar(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _errors.length,
                  itemBuilder: (_, i) => Text('• ${_errors[i]}', style: const TextStyle(color: Colors.red)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight,
              child: FilledButton(onPressed: () => Navigator.pop(context, _ok > 0 ? 'added' : null), child: const Text('Close')),
            ),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.editItem != null;
    final inset = MediaQuery.of(context).viewInsets.bottom;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 120),
        padding: EdgeInsets.only(bottom: inset),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Text(editing ? 'Edit Weight' : 'Add Weight', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const Spacer(),
                IconButton(onPressed: () => Navigator.pop(context, null), icon: const Icon(Icons.close)),
              ]),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: Text(_error, style: const TextStyle(color: Colors.red))),
              ],
              const SizedBox(height: 8),

              if (editing)
                _FormFields(model: _model, kg: _kg, dim: _dim, busy: _busy, onSubmit: _submitForm)
              else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TabBar(
                    controller: _tab, isScrollable: true,
                    tabs: const [
                      Tab(text: 'Upload File', icon: Icon(Icons.cloud_upload_outlined)),
                      Tab(text: 'Fill Form', icon: Icon(Icons.description_outlined)),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                AnimatedBuilder(
                  animation: _tab,
                  builder: (_, __) => AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: _tab.index == 0
                        ? _uploadSection()
                        : _FormFields(model: _model, kg: _kg, dim: _dim, busy: _busy, onSubmit: _submitForm),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _FormFields extends StatelessWidget {
  final TextEditingController model;
  final TextEditingController kg;
  final TextEditingController dim;
  final bool busy;
  final VoidCallback onSubmit;
  const _FormFields({
    required this.model,
    required this.kg,
    required this.dim,
    required this.busy,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    const pad = EdgeInsets.symmetric(vertical: 16, horizontal: 12);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          Expanded(child: TextField(controller: model, decoration: const InputDecoration(labelText: 'Model No', contentPadding: pad))),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: kg, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Weight Kg', contentPadding: pad))),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: dim, decoration: const InputDecoration(labelText: 'Dimension (e.g., 54x50x12)', contentPadding: pad))),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          OutlinedButton(onPressed: busy ? null : () { model.clear(); kg.clear(); dim.clear(); }, child: const Text('Reset')),
          const Spacer(),
          FilledButton(onPressed: busy ? null : onSubmit, child: const Text('Submit')),
        ]),
      ],
    );
  }
}
