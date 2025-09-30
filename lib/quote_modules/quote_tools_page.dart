// =============================================================
// FILE: lib/screens/quote_tools_page.dart
// UPDATES:
// - ADDED: Access control ('EV', 'V', 'NA'). Page blocks on 'NA', disables saves on 'V'.
// - INTEGRATED: AuthProvider to get session cookie instead of hardcoded login.
// - REPLACED: _bootstrap() to attach session and handle not-logged-in state.
// - Added a sort button to order items by Quantity (Ascending/Descending).
// - Fixed Qty overflow: Qty column 120px; table minWidth 1360; horizontal scroll.
// - Show AM NAME (never id) using new CustomerOption.amName.
// - Auto-select country remains; selected customer card kept.
// - ✅ MODIFIED: Replaced previous fix with a Stack layout to ensure the button is always fixed.
// =============================================================
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' as intl;
import 'package:excel/excel.dart' as excel_lib;
import 'package:file_selector/file_selector.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_saver/file_saver.dart' as saver;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import 'quote_tools_api.dart';


// ✅ NEW: Enum to manage the different sorting states for the product list.
enum SortOrder { none, qtyAsc, qtyDesc }

class QuoteToolsPage extends StatefulWidget {
  const QuoteToolsPage({super.key});
  @override
  State<QuoteToolsPage> createState() => _QuoteToolsPageState();
}

class _QuoteToolsPageState extends State<QuoteToolsPage> {
  final api = QuoteToolsApi();
  // --------- ACCESS STATE ---------
  String _access = 'NA'; // 'EV' | 'V' | 'NA'
  bool get _canEdit => _access == 'EV';
  bool get _viewOnly => _access == 'V';

  // --------- THEME TOKENS ---------
  static const _blue = Color(0xFF0D6EFD);
  static const _card = Color(0xFFF8FAFF);
  static const _stroke = Color(0xFFE7ECF5);
  static const _headerBg = Color(0xFFF1F6FF);
  static const _successDot = Color(0xFF22C55E);
  static const _pinkDot = Color(0xFFF472B6);
  // --------- FORM STATE ---------
  List<String> _senderOptions = [];
  String quoteType = 'Standard';
  String exWork = 'China';
  bool applyVat = false;
  String currency = 'USD';
  String discountType = '%';
  final shippingAmountCtrl = TextEditingController();
  final discountValueCtrl = TextEditingController();
  String shipmentType = 'CC';

  String? sender;
  final customerSearchCtrl = TextEditingController();
  CustomerOption? selectedCustomer;
  String? selectedCountry;

  final productInputCtrl = TextEditingController();
  bool _productBusy = false;
  List<ProductInfo> _fetched = [];
  final Map<String, _RowState> _rows = {};
  // ✅ NEW: State variable to track the current sorting order for the quantity column.
  SortOrder _sortOrder = SortOrder.none;
  num get subtotal => _rows.values.fold<num>(0, (p, e) => p + (e.qty * e.unitPrice));
  num get discountAmount {
    final v = num.tryParse(discountValueCtrl.text.trim()) ?? 0;
    return discountType == '%' ?
    (subtotal * (v / 100)) : v;
  }
  num get afterDiscount => (subtotal - discountAmount).clamp(0, double.infinity);
  num get vatPercent => applyVat ? 10 : 0;
  num get vatAmount => applyVat ?
  afterDiscount * (vatPercent / 100) : 0;
  num get shippingAmount => num.tryParse(shippingAmountCtrl.text.trim()) ?? 0;
  num get grandTotal => afterDiscount + vatAmount + shippingAmount;
  int get totalQty => _rows.values.fold<int>(0, (p, e) => p + e.qty);
  List<String> _countries = [];
  List<CustomerOption> _customerOptions = [];
  bool _loadingInit = true;
  @override
  void initState() {
    super.initState();
    discountValueCtrl.text = '0';
    shippingAmountCtrl.text = '0';
    _bootstrap();
  }

  @override
  void dispose() {
    shippingAmountCtrl.dispose();
    discountValueCtrl.dispose();
    productInputCtrl.dispose();
    customerSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    setState(() => _loadingInit = true);
    try {
      // 1) Get session from AuthProvider
      final auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn || auth.cookie == null || auth.cookie!.isEmpty) {
        _toast('Please login first to use Quote Tool', isError: true);
        _access = 'NA';
        setState(() => _loadingInit = false);
        return;
      }

      // 2) Attach cookie to API client (let CookieManager handle headers)
      api.setSessionCookie(auth.cookie!);

      // 🔐 NEW: Fetch access level
      _access = await api.getQuoteToolAccess();

      // 3) Proceed as before (if access is not NA)
      if (_access != 'NA') {
        _countries = await api.getCountries();
        _senderOptions = await api.getSenders();
        if (_senderOptions.isEmpty) {
          _senderOptions = const [
            'CHANGE Networks Ltd.',
            'CHANGE Networks (Shenzhen) Co.',
          ];
        }
      }
    } catch (e) {
      if (mounted) _toast('Init failed: $e', isError: true);
      _senderOptions = const [
        'CHANGE Networks Ltd.',
        'CHANGE Networks (Shenzhen) Co.',
      ];
      _access = 'NA';
    }
    if (mounted) setState(() => _loadingInit = false);
  }

  Map<String, int> _parseCodes(String input) {
    final tokens = input
        .replaceAll('\n', ' ')
        .replaceAll(',', ' ')
        .split(' ')
        .where((s) => s.trim().isNotEmpty)
        .toList();
    final map = <String, int>{};
    String? pendingCode;

    for (final token in tokens) {
      final qty = int.tryParse(token);
      if (qty != null) {
        // The token is a number (quantity)
        if (pendingCode != null) {
          // It belongs to the previously found code
          map[pendingCode] = (map[pendingCode] ?? 0) + qty;
          pendingCode = null; // Reset pending code
        }
      } else {
        // The token is a product code
        if (pendingCode != null) {
          // The previous code didn't have an explicit quantity, so it defaults to 1.
          map.putIfAbsent(pendingCode, () => 0);
          map[pendingCode] = map[pendingCode]! + 1;
        }
        // Set the current token as the new pending code
        pendingCode = token.toUpperCase();
      }
    }

    // After the loop, if there's still a pending code, it means it was the last item
    // and its quantity is 1.
    if (pendingCode != null) {
      map.putIfAbsent(pendingCode, () => 0);
      map[pendingCode] = map[pendingCode]! + 1;
    }
    return map;
  }

  Future<void> _resolveProducts() async {
    final mapping = _parseCodes(productInputCtrl.text);
    if (mapping.isEmpty) return;
    setState(() => _productBusy = true);
    try {
      final codes = mapping.keys.toList();
      final infos = await api.fetchProductData(codes);
      _fetched = infos;
      for (final code in codes) {
        final info = infos.firstWhere(
              (p) => p.code.toUpperCase() == code.toUpperCase(),
          orElse: () => ProductInfo(code: code),
        );
        _rows[code] = _RowState(
          code: code,
          desc: info.description ?? '',
          qty: mapping[code] ?? 1,
          unitPrice: (info.price ?? 0).toDouble(),
        );
      }
    } finally {
      setState(() => _productBusy = false);
    }
  }

  Future<void> _searchCustomers(String term) async {
    try {
      _customerOptions = await api.searchCustomers(term);
    } catch (_) {
      _customerOptions = [];
    }
    setState(() {});
  }

  void _selectCustomer(CustomerOption c) {
    setState(() {
      selectedCustomer = c;
      customerSearchCtrl.text = c.name;

      final country = (c.country ?? '').trim();
      if (country.isNotEmpty) {
        final existing = _countries.firstWhere(
              (x) => x.toLowerCase() == country.toLowerCase(),
          orElse: () => '',
        );

        if (existing.isEmpty) {
          _countries = [..._countries, country]..sort((a, b) => a.compareTo(b));
          selectedCountry = country;
        } else {
          selectedCountry = existing;
        }
      } else {
        selectedCountry = null;
      }
      _customerOptions.clear();
    });
  }

  Future<void> _submitToDb() async {
    if (_rows.isEmpty) return _toast('Add at least one item.');
    if (selectedCountry == null) return _toast('Select a country.');

    final items = _rows.values
        .map((e) => QuoteItem(
      productCode: e.code,
      description: e.desc,
      qty: e.qty,
      unitPrice: e.unitPrice,
    ))
        .toList();
    try {
      _busyDialog(message: 'Saving quote…');
      final quoteNo = await api.addQuote(
        quoteType: quoteType,
        exwork: [exWork],
        currency: currency,
        country: selectedCountry!,
        assignedCustomerId: selectedCustomer?.id,
        applyVat: applyVat,
        vatPercentage: vatPercent,
        customerType: 'Retail',
        quotationDate: DateTime.now(),
        discountType: discountType,
        discountValue: num.tryParse(discountValueCtrl.text) ?? 0,
        shippingAmount: shippingAmount,
        shippingType: shipmentType,
        products: items,
      );
      if (mounted) Navigator.of(context).pop();
      _toast('Saved • $quoteNo');
    } catch (e) {
      if (mounted) Navigator.of(context).pop();
      _toast('Failed to save: $e', isError: true);
    }
  }

  // ✅ NEW: This function cycles through the sorting states.
  void _toggleSortByQty() {
    setState(() {
      if (_sortOrder == SortOrder.none) {
        _sortOrder = SortOrder.qtyAsc;
      } else if (_sortOrder == SortOrder.qtyAsc) {
        _sortOrder = SortOrder.qtyDesc;
      } else {
        _sortOrder = SortOrder.none;
      }
    });
  }

  // ✅ NEW: Helper to get the correct icon for the sort button based on the current state.
  IconData _getSortIcon() {
    switch (_sortOrder) {
      case SortOrder.qtyAsc:
        return Icons.arrow_upward;
      case SortOrder.qtyDesc:
        return Icons.arrow_downward;
      case SortOrder.none:
      default:
        return Icons.filter_list;
    }
  }

  // ✅ NEW: Helper to get a descriptive tooltip for the sort button.
  String _getSortTooltip() {
    switch (_sortOrder) {
      case SortOrder.qtyAsc:
        return 'Sort by Qty: Ascending';
      case SortOrder.qtyDesc:
        return 'Sort by Qty: Descending';
      case SortOrder.none:
      default:
        return 'Filter by Quantity';
    }
  }

  // ==========================
  // Excel Export
  // ==========================
  Future<void> _generateExcel() async {
    if (_rows.isEmpty) {
      _toast('Add at least one item to generate a quote.', isError: true);
      return;
    }

    final excel = excel_lib.Excel.createExcel();

    const sheetName = 'Quotation';
    if (excel.sheets.keys.contains('Sheet1') && !excel.sheets.keys.contains(sheetName)) {
      excel.rename('Sheet1', sheetName);
    }
    final sheet = excel[sheetName];
    excel.setDefaultSheet(sheetName);
    if (excel.sheets.keys.contains('Sheet1') && sheetName != 'Sheet1') {
      excel.delete('Sheet1');
    }

    final titleStyle = excel_lib.CellStyle(
      bold: true,
      fontSize: 20,
      horizontalAlign: excel_lib.HorizontalAlign.Center,
    );
    final headerStyle = excel_lib.CellStyle(
      bold: true,
      backgroundColorHex: excel_lib.ExcelColor.fromHexString('#D3D3D3'),
      horizontalAlign: excel_lib.HorizontalAlign.Center,
    );
    final boldStyle = excel_lib.CellStyle(bold: true);

    final currencyFormat = excel_lib.NumFormat.custom(
      formatCode: '${_currencySymbol()}#,##0.00',
    );
    final currencyStyle = excel_lib.CellStyle(
      numberFormat: currencyFormat,
      horizontalAlign: excel_lib.HorizontalAlign.Right,
    );
    final currencyStyleBold = excel_lib.CellStyle(
      numberFormat: currencyFormat,
      bold: true,
      horizontalAlign: excel_lib.HorizontalAlign.Right,
    );
    void setCell(excel_lib.Data cell, dynamic value, {excel_lib.CellStyle? style}) {
      if (value is String) {
        cell.value = excel_lib.TextCellValue(value);
      } else if (value is int) {
        cell.value = excel_lib.IntCellValue(value);
      } else if (value is double) {
        cell.value = excel_lib.DoubleCellValue(value);
      } else if (value is num) {
        cell.value = excel_lib.DoubleCellValue(value.toDouble());
      }
      if (style != null) cell.cellStyle = style;
    }

    sheet.merge(
      excel_lib.CellIndex.indexByString('A1'),
      excel_lib.CellIndex.indexByString('F2'),
    );
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('A1')), 'Quotation', style: titleStyle);

    setCell(sheet.cell(excel_lib.CellIndex.indexByString('A4')), 'From:', style: boldStyle);
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('B4')), sender ?? (_senderOptions.isNotEmpty ? _senderOptions.first : '—'));
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('A5')), 'To:', style: boldStyle);
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('B5')), selectedCustomer?.name ?? 'Valued Customer');
    final lineB6 = [
      if (selectedCustomer?.person != null) selectedCustomer!.person,
      if ((selectedCustomer?.country ?? selectedCountry) != null) (selectedCustomer?.country ?? selectedCountry),
      if (selectedCustomer?.email != null) 'Email: ${selectedCustomer!.email}',
      if (selectedCustomer?.phone != null) 'Phone: ${selectedCustomer!.phone}',
      if (selectedCustomer?.amName != null) 'AM: ${selectedCustomer!.amName}',
    ].whereType<String>().join('  |  ');
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('B6')), lineB6.isEmpty ? '—' : lineB6);
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('E4')), 'Quote Date:', style: boldStyle);
    setCell(
      sheet.cell(excel_lib.CellIndex.indexByString('F4')),
      intl.DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('E5')), 'Currency:', style: boldStyle);
    setCell(sheet.cell(excel_lib.CellIndex.indexByString('F5')), currency);

    // Column widths (Qty widened to avoid overflow)
    sheet.setColumnWidth(0, 5);
    sheet.setColumnWidth(1, 22);
    sheet.setColumnWidth(2, 45);
    sheet.setColumnWidth(3, 8);
    sheet.setColumnWidth(4, 15);
    sheet.setColumnWidth(5, 15);
    final tableHeaders = ['#', 'Model', 'Description', 'Qty', 'Unit Price', 'Line Total'];
    sheet.appendRow(tableHeaders.map((e) => excel_lib.TextCellValue(e)).toList());
    final headerRowIndex = sheet.maxRows - 1;
    for (var c = 0; c < tableHeaders.length; c++) {
      sheet.cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: headerRowIndex)).cellStyle = headerStyle;
    }

    final items = _rows.values.toList();
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      sheet.appendRow([
        excel_lib.IntCellValue(i + 1),
        excel_lib.TextCellValue(it.code),
        excel_lib.TextCellValue(it.desc),
        excel_lib.IntCellValue(it.qty),
        excel_lib.DoubleCellValue(it.unitPrice.toDouble()),
        excel_lib.DoubleCellValue((it.qty * it.unitPrice).toDouble()),
      ]);
      final r = sheet.maxRows - 1;
      sheet.cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: r)).cellStyle = currencyStyle;
      sheet.cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: r)).cellStyle = currencyStyle;
    }

    sheet.appendRow([]);

    void appendTotalRow(String label, num value, {bool isBold = false}) {
      sheet.appendRow([
        excel_lib.TextCellValue(''),
        excel_lib.TextCellValue(''),
        excel_lib.TextCellValue(''),
        excel_lib.TextCellValue(''),
        excel_lib.TextCellValue(label),
        excel_lib.DoubleCellValue(value.toDouble()),
      ]);
      final r = sheet.maxRows - 1;
      sheet.cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: r)).cellStyle = boldStyle;
      sheet.cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: r)).cellStyle =
      isBold ? currencyStyleBold : currencyStyle;
    }

    appendTotalRow('Subtotal:', subtotal);
    if (discountAmount > 0) appendTotalRow('Discount:', -discountAmount);
    if (applyVat) appendTotalRow('VAT (${vatPercent.toStringAsFixed(0)}%):', vatAmount);
    if (shippingAmount > 0) appendTotalRow('Shipping:', shippingAmount);
    appendTotalRow('Grand Total:', grandTotal, isBold: true);

    final bytes = excel.save();
    if (bytes == null) {
      _toast('Failed to generate file bytes', isError: true);
      return;
    }

    final fileName = 'Quote_${intl.DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx';
    const mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    try {
      final location = await getSaveLocation(
        acceptedTypeGroups: [const XTypeGroup(label: 'Excel', extensions: ['xlsx'])],
        suggestedName: fileName,
      );
      if (location != null) {
        final x = XFile.fromData(Uint8List.fromList(bytes), name: fileName, mimeType: mime);
        await x.saveTo(location.path);
        _toast('Saved to: ${location.path}');
        return;
      }
    } catch (_) {}
    await saver.FileSaver.instance.saveFile(
      name: fileName.replaceAll('.xlsx', ''),
      bytes: Uint8List.fromList(bytes),
      ext: 'xlsx',
      mimeType: saver.MimeType.microsoftExcel,
    );
    _toast('Downloaded/Saved. On web, enable browser “Ask where to save each file”.');
  }

  // ==========================
  // PDF Export (unchanged from previous working version)
  // ==========================
  Future<void> _generatePdf() async {
    if (_rows.isEmpty) {
      _toast('Add at least one item to generate a quote.', isError: true);
      return;
    }

    try {
      final doc = pw.Document();
      final dateStr = intl.DateFormat('EEE, MMMM d, yyyy').format(DateTime.now());
      final qNo = 'Q${intl.DateFormat('yyMMdd-HHmm').format(DateTime.now())}';
      final companyName = sender ??
          (_senderOptions.isNotEmpty ? _senderOptions.first : '—');

      final contactName = selectedCustomer?.person ?? selectedCustomer?.name ?? 'Customer';
      final email = selectedCustomer?.email ?? '—';
      final phone = selectedCustomer?.phone ?? '—';
      final whatsapp = selectedCustomer?.whatsapp ?? '—';
      final amName = selectedCustomer?.amName ?? '—';
      final country = selectedCustomer?.country ?? selectedCountry ?? '—';

      String discountLabel() {
        final v = num.tryParse(discountValueCtrl.text.trim()) ??
            0;
        return discountType == '%' ? 'Discount (${v.toStringAsFixed(0)}%)' : 'Discount';
      }

      String shippingLabel() => 'Shipping: ${_shipmentTypeLabel()}';

      final base = pw.TextStyle(font: pw.Font.helvetica(), fontSize: 10);
      final bold = pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 10);
      final title = pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 20);
      final header = pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 11);

      pw.Widget kv(String k, String v) => pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('$k: ', style: bold),
          pw.Expanded(child: pw.Text(v, style: base)),
        ],
      );
      pw.Widget twoCols(List<pw.Widget> left, List<pw.Widget> right) => pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: left)),
          pw.SizedBox(width: 16),
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: right)),
        ],
      );
      final items = _rows.values.toList();

      doc.addPage(
        pw.MultiPage(
          margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 32),
          build: (context) => [
            pw.Center(child: pw.Text('Quotation', style: title)),
            pw.SizedBox(height: 14),
            twoCols(
              [
                kv('Company Name', companyName),
                kv('Contact Name', contactName),
                kv('Email', email),
                kv('Phone', phone),
                kv('WhatsApp', whatsapp),
                kv('Country', country),
              ],
              [
                kv('Quote #', qNo),
                kv('Date', dateStr),
                kv('Currency', currency),
                kv('AM Name', amName),
                kv('Ex Works', exWork),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.5),
              columnWidths: {
                0: pw.FixedColumnWidth(22),
                1: pw.FixedColumnWidth(38),
                2: const pw.FlexColumnWidth(2),
                3: const pw.FlexColumnWidth(4),
                4: pw.FixedColumnWidth(70),
                5: pw.FixedColumnWidth(80),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: PdfColors.grey300),
                  children: [
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('#', style: header)),
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('Qty', style: header)),
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('Model', style: header)),
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('Description', style: header)),
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('Unit  Price', style: header)),
                    pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('Line  Total', style: header)),
                  ],
                ),
                ...List.generate(items.length, (i) {
                  final it = items[i];
                  final line = it.qty * it.unitPrice;
                  return pw.TableRow(
                    children: [
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('${i + 1}', style: base)),
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('${it.qty}', style: base)),
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text(it.code, style: base)),
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text(it.desc, style: base)),
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text(_money(it.unitPrice), style: base)),
                      pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text(_money(line), style: base)),
                    ],
                  );
                }),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.end,
              children: [
                pw.Container(
                  width: 300,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey600, width: 0.5),
                  ),
                  child: pw.Column(
                    children: [
                      _totalRowPdf('Subtotal:', _money(subtotal), base, bold),
                      if (discountAmount > 0) _totalRowPdf('${discountLabel()}:', _money(-discountAmount), base, bold),
                      if (applyVat) _totalRowPdf('VAT (${vatPercent.toStringAsFixed(0)}%):', _money(vatAmount), base, bold),
                      if (shippingAmount > 0) _totalRowPdf('${shippingLabel()}', '+${_money(shippingAmount)}', base, bold),
                      _totalRowPdf('Total $totalQty', _money(grandTotal), base.copyWith(fontSize: 12), bold.copyWith(fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 18),
            pw.Text('Customer Details :', style: bold),
            pw.SizedBox(height: 6),
            pw.Text(selectedCustomer?.name ??
                '—', style: base),
          ],
        ),
      );
      final bytes = await doc.save();
      final fileName = 'Quote_${intl.DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';
      const mime = 'application/pdf';
      try {
        final location = await getSaveLocation(
          acceptedTypeGroups: [const XTypeGroup(label: 'PDF', extensions: ['pdf'])],
          suggestedName: fileName,
        );
        if (location != null) {
          final x = XFile.fromData(Uint8List.fromList(bytes), name: fileName, mimeType: mime);
          await x.saveTo(location.path);
          _toast('Saved to: ${location.path}');
          return;
        }
      } catch (_) {}
      await saver.FileSaver.instance.saveFile(
        name: fileName.replaceAll('.pdf', ''),
        bytes: Uint8List.fromList(bytes),
        ext: 'pdf',
        mimeType: saver.MimeType.pdf,
      );
      _toast('Downloaded/Saved. On web, enable browser “Ask where to save each file”.');
    } catch (e) {
      _toast('PDF failed: $e', isError: true);
    }
  }

  pw.Widget _totalRowPdf(String label, String value, pw.TextStyle base, pw.TextStyle bold) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5),
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: bold),
          pw.Text(value, style: base),
        ],
      ),
    );
  }

  String _shipmentTypeLabel() {
    switch (shipmentType) {
      case 'D2D':
        return 'Door to Door (DDU)';
      case 'CC':
        return 'Courier (CC)';
      case 'D2A':
        return 'Door to Airport (D2A)';
      case 'AIC':
        return 'Airport to Airport (AIC)';
      default:
        return shipmentType;
    }
  }

  String _currencySymbol() {
    switch (currency) {
      case 'AED':
        return 'AED ';
      case 'RMB':
        return '¥';
      case 'USD':
      default:
        return '\$';
    }
  }

  Future<void> _showImportDialog() async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Import Products'),
          content: _ImportDialogContent(
            onImport: (String content) {
              productInputCtrl.text = content;
              _resolveProducts();
            },
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('Cancel'),
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inter = GoogleFonts.interTextTheme(theme.textTheme);

    // 🔐 Block page for NA access
    if (_access == 'NA' && !_loadingInit) {
      return Theme(
        data: theme.copyWith(textTheme: inter),
        child: Scaffold(
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(64),
            child: _TopBar(onNew: _resetForm, onGeneratePdf: () {}, onGenerateXl: () {}),
          ),
          body: const Center(
            child: Text(
              'You do not have access to Quote Tools.',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      );
    }

    return Theme(
      data: theme.copyWith(
        textTheme: inter,
        scaffoldBackgroundColor: Colors.white,
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: _outline(),
          enabledBorder: _outline(),
          focusedBorder: _outline(color: _blue, w: 1.5),
        ),
      ),
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: _TopBar(onNew: _resetForm, onGeneratePdf: _generatePdf, onGenerateXl: _generateExcel),
        ),
        body: _loadingInit
            ? const Center(child: CircularProgressIndicator())
        // ✅ MODIFICATION: The body is now a Stack to layer the button on top of the list.
            : Stack(
          children: [
            // This is the main scrollable content.
            ListView(
              // ✅ MODIFICATION: Padding is added to the list itself. The large bottom
              // value ensures the last item in the list is not hidden by the button.
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 100),
              children: [
                // 🔐 Optional UX sugar: Add a banner when _viewOnly
                if (_viewOnly)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16.0),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF7E6),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFFE0A3)),
                      ),
                      child: const Text('View mode: Adding to DB is disabled for your account.'),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 7,
                      child: Column(
                        children: [
                          _sectionShell(
                            title: 'Product Search',
                            dotColor: _successDot,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _iconBtn(Icons.file_upload, 'Import Products', _showImportDialog),
                                const SizedBox(width: 8),
                                _iconBtn(_getSortIcon(), _getSortTooltip(), _toggleSortByQty),
                                const SizedBox(width: 8),
                                _iconBtn(Icons.delete_outline, 'Clear All Items', () {
                                  productInputCtrl.clear();
                                  _fetched = [];
                                  _rows.clear();
                                  setState(() {});
                                }, danger: true),
                              ],
                            ),
                            body: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _searchBar(hint: 'Search by model, brand, or description…'),
                                const SizedBox(height: 14),
                                SizedBox(
                                  height: 160,
                                  child: TextField(
                                    controller: productInputCtrl,
                                    maxLines: 100,
                                    style: const TextStyle(fontSize: 14, height: 1.4),
                                    decoration: const InputDecoration(
                                      hintText:
                                      'Enter products with quantities (e.g., ABC123 5, DEF456 10)\n'
                                          'Format examples: • ABC123 5   • DEF456 10   • GHT789 2',
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _blue,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                    ),
                                    onPressed: _productBusy ? null : _resolveProducts,
                                    icon: _productBusy
                                        ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                        : const Icon(Icons.playlist_add_check),
                                    label: Text(_productBusy ? 'Processing…' : 'Process Items'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          _optionsGrid(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 5,
                      child: _sectionShell(
                        title: 'Customer Details',
                        dotColor: _pinkDot,
                        body: Column(
                          children: [
                            _dropdownCard(
                              label: 'From',
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: sender,
                                  hint: const Text('Select sender'),
                                  isExpanded: true,
                                  items: _senderOptions
                                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                                      .toList(),
                                  onChanged: (v) => setState(() => sender = v),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            _dropdownCard(
                              label: 'Customer',
                              action: _smallAdd(),
                              child: Column(
                                children: [
                                  TextField(
                                    controller: customerSearchCtrl,
                                    decoration: const InputDecoration(
                                      hintText: 'Search for a customer…',
                                      suffixIcon: Icon(Icons.arrow_drop_down),
                                    ),
                                    onChanged: (v) => _searchCustomers(v),
                                  ),
                                  if (_customerOptions.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxHeight: 300),
                                      child: Material(
                                        elevation: 2,
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(12),
                                        clipBehavior: Clip.antiAlias,
                                        child: ListView.separated(
                                          padding: EdgeInsets.zero,
                                          shrinkWrap: true,
                                          itemCount: _customerOptions.length,
                                          separatorBuilder: (_, __) =>
                                          const Divider(height: 1, color: _stroke),
                                          itemBuilder: (context, i) {
                                            final c = _customerOptions[i];
                                            final top = c.name;
                                            final line1 = [
                                              if (c.country != null) c.country,
                                              if (c.person != null) 'Contact: ${c.person}',
                                            ].whereType<String>().join('  •  ');
                                            final line2 = [
                                              if (c.email != null) 'Email: ${c.email}',
                                              if (c.phone != null) 'Phone: ${c.phone}',
                                              if (c.whatsapp != null) 'WhatsApp: ${c.whatsapp}',
                                            ].whereType<String>().join('   |   ');
                                            final line3 = [
                                              if (c.amName != null && c.amName!.trim().isNotEmpty)
                                                'AM: ${c.amName}',
                                            ].whereType<String>().join('   |   ');
                                            return ListTile(
                                              contentPadding: const EdgeInsets.symmetric(
                                                  horizontal: 12, vertical: 8),
                                              leading: CircleAvatar(
                                                backgroundColor: _stroke,
                                                child: const Icon(Icons.business,
                                                    size: 18, color: Colors.black54),
                                              ),
                                              title: Text(
                                                top,
                                                style: const TextStyle(
                                                    fontWeight: FontWeight.w700, fontSize: 14),
                                              ),
                                              subtitle: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  if (line1.isNotEmpty)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(line1, style: const TextStyle(fontSize: 12)),
                                                    ),
                                                  if (line2.isNotEmpty)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(line2, style: const TextStyle(fontSize: 12)),
                                                    ),
                                                  if (line3.isNotEmpty)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(line3, style: const TextStyle(fontSize: 12)),
                                                    ),
                                                ],
                                              ),
                                              onTap: () => _selectCustomer(c),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            _dropdownCard(
                              label: 'Location',
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: selectedCountry,
                                  hint: const Text('Select a country'),
                                  isExpanded: true,
                                  items: _countries
                                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                                      .toList(growable: false),
                                  onChanged: (v) => setState(() => selectedCountry = v),
                                ),
                              ),
                            ),
                            if (selectedCustomer != null) ...[
                              const SizedBox(height: 16),
                              _customerInfoCard(selectedCustomer!),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                _quoteItemsTable(),
                const SizedBox(height: 28),
                _totalsRow(),
                const SizedBox(height: 34),
              ],
            ),
            // This is the fixed button, layered on top of the ListView.
            Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: ElevatedButton(
                  // 🔐 Disable button in View mode
                  onPressed: _viewOnly ? null : _submitToDb,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Add to DB'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _customerInfoCard(CustomerOption c) {
    String orDash(String? v) => (v == null || v.trim().isEmpty) ? '—' : v.trim();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFEAF2FF),
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person, color: _blue, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Text(orDash(c.person), style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 10),
                _infoLine(Icons.email_outlined, orDash(c.email)),
                const SizedBox(height: 6),
                _infoLine(Icons.phone, 'WhatsApp: ${orDash(c.whatsapp)}'),
                const SizedBox(height: 6),
                _infoLine(Icons.location_on_outlined, orDash(c.country)),
                if (c.amName != null && c.amName!.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _infoLine(Icons.badge_outlined, 'Account Manager: ${c.amName}'),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoLine(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Colors.black87),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
      ],
    );
  }

  OutlineInputBorder _outline({Color color = _stroke, double w = 1}) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: color, width: w));
  Widget _sectionShell({
    required String title,
    required Color dotColor,
    Widget? trailing,
    required Widget body,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _stroke),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Container(
            height: 44,
            decoration: BoxDecoration(
              color: _headerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _stroke),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                const SizedBox(width: 12),
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (trailing != null) trailing,
              ],
            ),
          ),
          const SizedBox(height: 12),
          body,
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, String tip, VoidCallback onTap, {bool danger = false}) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: danger ? const Color(0xFFFFE4E6) : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _stroke),
          ),
          child: Icon(icon, size: 18, color: danger ? const Color(0xFFDC2626) : Colors.black87),
        ),
      ),
    );
  }

  Widget _searchBar({required String hint}) {
    return TextField(
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
      ),
    );
  }

  Widget _smallAdd() {
    return SizedBox(
      height: 34,
      width: 34,
      child: ElevatedButton(
        onPressed: _noop,
        style: ElevatedButton.styleFrom(
          backgroundColor: _blue,
          foregroundColor: Colors.white,
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: const Icon(Icons.add, size: 18),
      ),
    );
  }

  Widget _dropdownCard({required String label, required Widget child, Widget? action}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            if (action != null) action!,
          ]),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _optionsGrid() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Wrap(spacing: 16, runSpacing: 16, children: [
            _chipGroup('Quote Type', ['Basic', 'Standard'], quoteType, (v) => setState(() => quoteType = v)),
            _chipGroup('Ex Works', ['Dubai', 'China'], exWork, (v) => setState(() => exWork = v)),
            _switchTile('Apply VAT', applyVat, (v) => setState(() => applyVat = v)),
            _chipGroup('Currency', ['USD', 'AED', 'RMB'], currency, (v) => setState(() => currency = v)),
            _chipGroup('Discount Type', ['%', 'Fixed'], discountType, (v) => setState(() => discountType = v)),
            _field('Shipping Amount', shippingAmountCtrl, suffix: _currencySuffix()),
            _field('Discount Value', discountValueCtrl, suffix: discountType == '%' ? const Text('%') : _currencySuffix()),
            _chipGroup('Shipment type', ['D2D', 'CC', 'D2A', 'AIC'], shipmentType, (v) => setState(() => shipmentType = v)),
          ]),
        ],
      ),
    );
  }

  Widget _chipGroup(String label, List<String> options, String value, ValueChanged<String> onChanged) {
    return SizedBox(
      width: 340,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            children: options.map((o) {
              final selected = o == value;
              return ChoiceChip(
                label: Text(o),
                selected: selected,
                onSelected: (_) => onChanged(o),
                labelStyle: TextStyle(
                  color: selected ? Colors.white : Colors.black87,
                  fontWeight: FontWeight.w600,
                ),
                selectedColor: _blue,
                backgroundColor: Colors.white,
                side: const BorderSide(color: _stroke),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _switchTile(String label, bool value, ValueChanged<bool> onChanged) {
    return SizedBox(
      width: 340,
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _field(String label, TextEditingController c, {Widget? suffix}) {
    return SizedBox(
      width: 340,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(signed: false, decimal: true),
            decoration: InputDecoration(
              suffixIcon: suffix == null ? null : Padding(padding: const EdgeInsets.all(10), child: suffix),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    );
  }

  Widget _currencySuffix() => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Text(_currencySymbol()),
  );
  // ======= Quote Items (scrollable + wider Qty column) =======
  Widget _quoteItemsTable() {
    const double tableMinWidth = 1360;
    final header = Container(
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFFEFF5FF),
        border: Border.all(color: _stroke),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: const Row(
        children: [
          _H(width: 60, text: '#'),
          _H(width: 120, text: 'Qty'),
          _H(width: 220, text: 'Model'),
          _H(width: 460, text: 'Description'),
          _H(width: 160, text: 'Unit Price'),
          _H(width: 160, text: 'Line Total'),
          _H(width: 140, text: 'Action'),
        ],
      ),
    );
    final rows = _rows.values.toList();

    // ✅ NEW: Sort the list of rows based on the current `_sortOrder` state before rendering.
    if (_sortOrder == SortOrder.qtyAsc) {
      rows.sort((a, b) => a.qty.compareTo(b.qty));
    } else if (_sortOrder == SortOrder.qtyDesc) {
      rows.sort((a, b) => b.qty.compareTo(a.qty));
    }

    final tableBody = Column(
      children: [
        header,
        if (rows.isEmpty)
          Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.all(16),
            child: const _Muted('Total Items: 0'),
          )
        else
          Column(
            children: [
              for (var i = 0; i < rows.length; i++) _row(i, rows[i]),
              Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.all(16),
                child: _Muted('Total Items: ${rows.length}'),
              ),
            ],
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(16),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: tableMinWidth),
          child: tableBody,
        ),
      ),
    );
  }

  Widget _row(int i, _RowState e) {
    final line = e.qty * e.unitPrice;
    return Container(
      height: 56,
      color: i.isEven ? const Color(0xFFFFF9C4).withOpacity(.35) : Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          _Cell(width: 60, child: Text('${i + 1}')),
          _Cell(
            width: 120,
            child: _spinBox(value: e.qty, onChanged: (v) => setState(() => e.qty = v.clamp(1, 9999))),
          ),
          _Cell(width: 220, child: Text(e.code, style: const TextStyle(color: _blue, fontWeight: FontWeight.w600))),
          _Cell(
            width: 460,
            child: TextField(
              controller: e.descCtrl,
              decoration: const InputDecoration(hintText: 'Enter description'),
              onChanged: (_) => e.desc = e.descCtrl.text,
            ),
          ),
          _Cell(
            width: 160,
            child: TextField(
              controller: e.unitCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(hintText: 'Enter unit price'),
              onChanged: (_) => setState(() => e.unitPrice = num.tryParse(e.unitCtrl.text) ?? 0),
            ),
          ),
          _Cell(
            width: 160,
            child: Text(_money(line), style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.green)),
          ),
          _Cell(
            width: 140,
            child: Row(
              children: [
                TextButton(onPressed: () => setState(() => _rows.remove(e.code)), child: const Text('Remove')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalsRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            children: [
              _miniCard(
                child: Row(
                  children: [
                    const Text('Discount: ', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: discountValueCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          suffixIcon: Padding(
                            padding: const EdgeInsets.all(10),
                            child: discountType == '%' ? const Text('%') : _currencySuffix(),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _miniCard(
                child: Row(
                  children: [
                    const Text('Shipping: ', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: shippingAmountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          suffixIcon: Padding(
                            padding: const EdgeInsets.all(10),
                            child: _currencySuffix(),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _miniCard(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Subtotal:', style: TextStyle(fontWeight: FontWeight.w600)),
                    Text(_money(subtotal)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _totalGradient(grandTotal),
            ],
          ),
        ),
      ],
    );
  }

  Widget _miniCard({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _stroke),
      ),
      padding: const EdgeInsets.all(12),
      child: child,
    );
  }

  Widget _totalGradient(num v) {
    return Container(
      height: 60,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          colors: [_blue, Color(0xFF7C61FF)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        boxShadow: const [BoxShadow(color: Color(0x330D6EFD), blurRadius: 12, offset: Offset(0, 6))],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('Total:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
          Text(_money(v), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
        ],
      ),
    );
  }

  String _money(num v) {
    final String symbol;
    switch (currency) {
      case 'AED':
        symbol = 'AED ';
        break;
      case 'RMB':
        symbol = '¥';
        break;
      case 'USD':
      default:
        symbol = '\$';
        break;
    }
    final f = intl.NumberFormat.currency(locale: 'en_US', symbol: symbol, decimalDigits: 2);
    return f.format(v);
  }

  void _resetForm() {
    setState(() {
      quoteType = 'Standard';
      exWork = 'China';
      applyVat = false;
      currency = 'USD';
      discountType = '%';
      shippingAmountCtrl.text = '0';
      discountValueCtrl.text = '0';
      shipmentType = 'CC';
      sender = null;
      selectedCustomer = null;
      selectedCountry = null;
      productInputCtrl.clear();
      _rows.clear();
      _fetched = [];
      _customerOptions = [];
    });
  }

  void _toast(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red : Colors.black87,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _busyDialog({String message = 'Please wait…'}) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Row(
          children: [
            const SizedBox(width: 4),
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }

  Widget _spinBox({required int value, required ValueChanged<int> onChanged}) {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          _spinBtn(Icons.remove, () => onChanged(value - 1)),
          Expanded(
            child: Center(
              child: Text(
                '$value',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
          ),
          _spinBtn(Icons.add, () => onChanged(value + 1)),
        ],
      ),
    );
  }

  Widget _spinBtn(IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 36,
        height: 40,
        child: Icon(icon, size: 18),
      ),
    );
  }

  // ✅ MODIFIED: Changed _noop to a private method for clarity as it is used in one place now.
  void _noop() {}
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onNew, required this.onGeneratePdf, required this.onGenerateXl});
  final VoidCallback onNew;
  final VoidCallback onGeneratePdf;
  final VoidCallback onGenerateXl;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(color: Colors.white, boxShadow: [
        BoxShadow(color: Color(0x11000000), blurRadius: 10, offset: Offset(0, 2)),
      ]),
      child: Row(
        children: [
          const Text('Quote Tool', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(width: 16),
          Expanded(
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Search by model, brand, or description…',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: const Color(0xFFF8FAFF),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE7ECF5)),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _btn('+ New Quote', onNew),
          const SizedBox(width: 8),
          _btn('Generate Quote(xl)', onGenerateXl),
          const SizedBox(width: 8),
          _btn('Generate Quote(pdf)', onGeneratePdf),
        ],
      ),
    );
  }

  static Widget _btn(String label, VoidCallback onTap) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF0D6EFD),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        elevation: 0,
      ),
      child: Text(label),
    );
  }
}

class _RowState {
  _RowState({
    required this.code,
    required this.desc,
    required this.qty,
    required this.unitPrice,
  })  : descCtrl = TextEditingController(text: desc),
        unitCtrl = TextEditingController(text: intl.NumberFormat('#0.##').format(unitPrice));
  final String code;
  String desc;
  int qty;
  num unitPrice;
  final TextEditingController descCtrl;
  final TextEditingController unitCtrl;
}

class _H extends StatelessWidget {
  const _H({required this.width, required this.text});
  final double width;
  final String text;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.width, required this.child});
  final double width;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: child,
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Text(text, style: const TextStyle(color: Colors.black54, fontStyle: FontStyle.italic));
  }
}

class _ImportDialogContent extends StatefulWidget {
  const _ImportDialogContent({required this.onImport});

  final ValueChanged<String> onImport;

  @override
  State<_ImportDialogContent> createState() => _ImportDialogContentState();
}

class _ImportDialogContentState extends State<_ImportDialogContent> {
  late final TextEditingController _pasteCtrl;

  @override
  void initState() {
    super.initState();
    _pasteCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndReadFile() async {
    const typeGroup = XTypeGroup(label: 'Text Files', extensions: ['txt']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file != null) {
      try {
        final content = await file.readAsString();
        if (mounted) {
          Navigator.of(context).pop(); // Close dialog on success
          widget.onImport(content);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to read file: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: SizedBox(
        width: 500,
        height: 350,
        child: Column(
          children: [
            const TabBar(
              labelColor: Colors.black87,
              tabs: [
                Tab(icon: Icon(Icons.paste), text: 'Paste Text'),
                Tab(icon: Icon(Icons.upload_file), text: 'Import File'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  // Tab 1: Paste Text
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pasteCtrl,
                            maxLines: 100,
                            decoration: const InputDecoration(
                              hintText: 'Paste product codes and quantities here...\n(e.g., ABC 10, XYZ 5)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () {
                            if (_pasteCtrl.text.trim().isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Paste field is empty.'), backgroundColor: Colors.orange),
                              );
                              return;
                            }
                            Navigator.of(context).pop();
                            widget.onImport(_pasteCtrl.text);
                          },
                          child: const Text('Import Pasted Text'),
                        ),
                      ],
                    ),
                  ),
                  // Tab 2: Import File
                  Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _pickAndReadFile,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Select a .txt File'),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'The file content will be processed.',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}