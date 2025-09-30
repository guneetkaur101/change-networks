import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:csv/csv.dart';
import 'package:intl/intl.dart';
import 'package:google_fonts/google_fonts.dart';
import 'Products_model.dart';
import 'navigator_utils.dart';

import 'api_new.dart';

class ProductTable extends StatefulWidget {
  final List<Product> allProducts;
  final Function(Product) onEdit;    // delegate to parent (optimistic)
  final Function(Product) onDelete;  // delegate to parent (optimistic)
  final VoidCallback onRefresh;      // used by bulk delete

  const ProductTable({
    super.key,
    required this.allProducts,
    required this.onEdit,
    required this.onDelete,
    required this.onRefresh,
  });

  @override
  State<ProductTable> createState() => _ProductTableState();
}

class _ProductTableState extends State<ProductTable> with TickerProviderStateMixin {
  // ===== State =====
  List<Product> _selectedProducts = [];
  String _searchQuery = '';
  final int _rowsPerPage = 25;
  int _currentPage = 0;

  // Column visibility + pin-left (optional)
  final Map<String, bool> _visible = {
    'qty': true,
    'model': true,
    'price': true,
    'condition': true,
    'stock': true,
    'brand': true,
    'category': true,
    'series': true,
    'description': true,
    'exwork': true,
    'remark': true,
  };
  final Set<String> _pinned = {'model'};

  final NumberFormat _intFmt = NumberFormat('#,##0');

  // ===== Column widths =====
  static const double _wSelect = 64;
  static const double _wModel = 200;
  static const double _wBrand = 120;
  static const double _wExWork = 110;
  static const double _wQty = 90;
  static const double _wStock = 130;
  static const double _wCondition = 130;
  static const double _wCategory = 140;
  static const double _wSeries = 130;
  static const double _wRemark = 220;
  static const double _wDescription = 320;
  static const double _wL = 120;
  static const double _wActions = 120;

  // Colors
  final Color _headerBg = const Color(0xFFE3F2FD);
  final Color _headerFg = const Color(0xFF0D47A1);

  // Column menu overlay
  final GlobalKey _menuBtnKey = GlobalKey();
  OverlayEntry? _menuEntry;
  AnimationController? _menuController;
  bool get _menuOpen => _menuEntry != null;

  List<Product> get _filteredProducts {
    final q = _searchQuery;
    return widget.allProducts.where((p) {
      return p.modelNo.toLowerCase().contains(q) ||
          p.brand.toLowerCase().contains(q) ||
          p.description.toLowerCase().contains(q) ||
          p.category.toLowerCase().contains(q) ||
          p.series.toLowerCase().contains(q) ||
          p.remark.toLowerCase().contains(q);
    }).toList();
  }

  void _search(String val) {
    setState(() {
      _searchQuery = val.toLowerCase();
      _currentPage = 0;
    });
  }

  // ===== CSV Export / Delete Selected =====
  Future<void> _exportSelectedToCSV() async {
    final List<List<String>> csvData = [
      [
        "Brand", "ExWork", "Qty", "Model No", "Description",
        "Stock", "Condition", "Category", "Series", "Remark", "L1", "L2"
      ],
      ..._selectedProducts.map((p) => [
        p.brand,
        p.exWork,
        p.qty.toString(),
        p.modelNo,
        p.description,
        p.stockStatus,
        p.conditionStatus,
        p.category,
        p.series,
        p.remark,
        (p.price.lvl1 ?? '').toString(),
        (p.price.lvl2 ?? '').toString(),
      ])
    ];

    final csv = const ListToCsvConverter().convert(csvData);
    final dir = await getDownloadsDirectory() ?? await getTemporaryDirectory();
    final file = File("${dir.path}/exported_products.csv");
    await file.writeAsString(csv);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Exported to ${file.path}")),
    );
  }

  // ===== Custom slide-up-to-center dialog helper (used by bulk delete) =====
  Future<T?> _showSlideDialog<T>({required Widget child}) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dialog',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (context, anim1, anim2) => SafeArea(child: Center(child: child)),
      transitionBuilder: (context, anim, secondary, widgetChild) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 0.25), end: Offset.zero).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.98, end: 1.0).animate(curved),
              child: widgetChild,
            ),
          ),
        );
      },
    );
  }

  // Bulk delete (kept inside table)
  Future<void> _deleteSelected() async {
    if (_selectedProducts.isEmpty) return;
    final confirmed = await _showSlideDialog<bool>(
      child: _ConfirmDialog(
        title: "Delete ${_selectedProducts.length} selected?",
        body: "This will permanently remove ${_selectedProducts.length} product(s).",
        confirmLabel: "Delete all",
        confirmColor: Colors.red,
      ),
    );
    if (confirmed == true) {
      for (var p in _selectedProducts) {
        await ApiService().deleteProduct(p.id);
      }
      setState(() => _selectedProducts.clear());
      widget.onRefresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Selected products deleted")),
      );
    }
  }

  // ===== Helpers =====
  Widget _header(String title, double width) {
    return SizedBox(
      width: width,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w700, color: _headerFg),
      ),
    );
  }

  DataCell _cell(
      String? text,
      double width, {
        bool alignRight = false,
        Widget? childOverride,
      }) {
    final String value = (text ?? '').trim();

    if (childOverride != null) {
      final child = SizedBox(width: width, child: childOverride);
      if (value.isEmpty) return DataCell(child);
      return DataCell(
        Tooltip(message: value, waitDuration: const Duration(milliseconds: 400), child: child),
      );
    }

    final child = SizedBox(
      width: width,
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
      ),
    );

    if (value.isEmpty) return DataCell(child);
    return DataCell(
      Tooltip(message: value, waitDuration: const Duration(milliseconds: 400), child: child),
    );
  }

  num? _toNum(dynamic v) {
    if (v == null) return null;
    if (v is num) return v;
    return num.tryParse(v.toString().trim());
  }

  DataCell _intCell(num? value, double width) {
    if (value == null) return DataCell(SizedBox(width: width));
    final s = _intFmt.format(value);
    final style = GoogleFonts.robotoMono(fontSize: 14);

    final child = SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            s,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: style,
            textAlign: TextAlign.left,
            textWidthBasis: TextWidthBasis.parent,
          ),
        ),
      ),
    );

    return DataCell(Tooltip(message: s, child: child));
  }

  void _toggleMenu() {
    if (_menuOpen) {
      final ctrl = _menuController;
      if (ctrl != null) {
        ctrl.reverse().whenComplete(() {
          _menuEntry?.remove();
          _menuEntry = null;
          _menuController?.dispose();
          _menuController = null;
          if (mounted) setState(() {});
        });
      } else {
        _menuEntry?.remove();
        _menuEntry = null;
        if (mounted) setState(() {});
      }
      return;
    }

    final btnCtx = _menuBtnKey.currentContext;
    if (btnCtx == null) return;

    final buttonBox = btnCtx.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(btnCtx, rootOverlay: true);
    final overlayBox = overlay?.context.findRenderObject() as RenderBox?;
    if (buttonBox == null || overlay == null || overlayBox == null) return;

    final topLeft = buttonBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    final bottomRight = buttonBox.localToGlobal(buttonBox.size.bottomRight(Offset.zero), ancestor: overlayBox);
    final anchor = Rect.fromPoints(topLeft, bottomRight);

    _menuController?.dispose();
    _menuController = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));

    final fade = CurvedAnimation(parent: _menuController!, curve: Curves.easeOut);
    final slide = Tween<Offset>(begin: const Offset(0, -0.02), end: Offset.zero)
        .animate(CurvedAnimation(parent: _menuController!, curve: Curves.easeOut));

    _menuEntry = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _toggleMenu,
            ),
          ),
          Positioned(
            left: anchor.left,
            top: anchor.bottom + 6,
            child: FadeTransition(
              opacity: fade,
              child: SlideTransition(
                position: slide,
                child: Material(
                  elevation: 8,
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320, maxHeight: 420),
                    child: _ColumnMenu(
                      initialVisible: Map<String, bool>.from(_visible),
                      initialPinned: Set<String>.from(_pinned),
                      onApply: (v, p) {
                        setState(() {
                          _visible
                            ..clear()
                            ..addAll(v);
                          _pinned
                            ..clear()
                            ..addAll(p);
                        });
                      },
                      onClose: _toggleMenu,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    overlay.insert(_menuEntry!);
    _menuController!.forward();
    setState(() {});
  }

  List<String> _activeColumnOrder() {
    final keys = <String>[
      if (_pinned.contains('model') && (_visible['model'] ?? true)) 'model',
      if (_pinned.contains('qty') && (_visible['qty'] ?? true)) 'qty',
      if (_pinned.contains('price') && (_visible['price'] ?? true)) 'price',
      if (_pinned.contains('condition') && (_visible['condition'] ?? true)) 'condition',
      if (_pinned.contains('stock') && (_visible['stock'] ?? true)) 'stock',
      if (_pinned.contains('brand') && (_visible['brand'] ?? true)) 'brand',
      if (_pinned.contains('category') && (_visible['category'] ?? true)) 'category',
      if (_pinned.contains('series') && (_visible['series'] ?? true)) 'series',
      if (_pinned.contains('description') && (_visible['description'] ?? true)) 'description',
      if (_pinned.contains('exwork') && (_visible['exwork'] ?? true)) 'exwork',
      if (_pinned.contains('remark') && (_visible['remark'] ?? true)) 'remark',
      if (!_pinned.contains('model') && (_visible['model'] ?? true)) 'model',
      if (!_pinned.contains('qty') && (_visible['qty'] ?? true)) 'qty',
      if (!_pinned.contains('price') && (_visible['price'] ?? true)) 'price',
      if (!_pinned.contains('condition') && (_visible['condition'] ?? true)) 'condition',
      if (!_pinned.contains('stock') && (_visible['stock'] ?? true)) 'stock',
      if (!_pinned.contains('brand') && (_visible['brand'] ?? true)) 'brand',
      if (!_pinned.contains('category') && (_visible['category'] ?? true)) 'category',
      if (!_pinned.contains('series') && (_visible['series'] ?? true)) 'series',
      if (!_pinned.contains('description') && (_visible['description'] ?? true)) 'description',
      if (!_pinned.contains('exwork') && (_visible['exwork'] ?? true)) 'exwork',
      if (!_pinned.contains('remark') && (_visible['remark'] ?? true)) 'remark',
    ];
    return keys;
  }

  @override
  void dispose() {
    if (_menuOpen) {
      _menuEntry?.remove();
      _menuEntry = null;
    }
    _menuController?.dispose();
    _menuController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = _filteredProducts;
    final start = _currentPage * _rowsPerPage;
    final end = (_currentPage + 1) * _rowsPerPage;
    final pageItems = products.sublist(start, end > products.length ? products.length : end);

    final totalWidth = _wSelect +
        (_visible['model']! ? _wModel : 0) +
        (_visible['brand']! ? _wBrand : 0) +
        (_visible['exwork']! ? _wExWork : 0) +
        (_visible['qty']! ? _wQty : 0) +
        (_visible['stock']! ? _wStock : 0) +
        (_visible['condition']! ? _wCondition : 0) +
        (_visible['category']! ? _wCategory : 0) +
        (_visible['series']! ? _wSeries : 0) +
        (_visible['remark']! ? _wRemark : 0) +
        (_visible['description']! ? _wDescription : 0) +
        (_visible['price']! ? _wL + _wL : 0) +
        _wActions +
        12 * 16;

    final order = _activeColumnOrder();

    return Column(
      children: [
        // ===== Top bar =====
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: _search,
                  decoration: InputDecoration(
                    hintText: "Search model/brand/description...",
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton.outlined(
                key: _menuBtnKey,
                tooltip: "Columns",
                onPressed: _toggleMenu,
                icon: const Icon(Icons.view_column),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                icon: const Icon(Icons.download),
                onPressed: _selectedProducts.isEmpty ? null : _exportSelectedToCSV,
                label: const Text("Export Selected"),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                icon: const Icon(Icons.delete_forever),
                onPressed: _selectedProducts.isEmpty ? null : _deleteSelected,
                label: const Text("Delete Selected"),
              ),
            ],
          ),
        ),

        // ===== Table =====
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: totalWidth),
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: DataTable(
                  dataRowMinHeight: 46,
                  dataRowMaxHeight: 46,
                  columnSpacing: 16,
                  headingRowColor: MaterialStateProperty.all(_headerBg),
                  columns: [
                    DataColumn(label: _header("Select", _wSelect)),
                    ...order.expand((key) {
                      switch (key) {
                        case 'model':       return [DataColumn(label: _header("Model No", _wModel))];
                        case 'brand':       return [DataColumn(label: _header("Brand", _wBrand))];
                        case 'exwork':      return [DataColumn(label: _header("ExWork", _wExWork))];
                        case 'qty':         return [DataColumn(label: _header("Qty", _wQty))];
                        case 'stock':       return [DataColumn(label: _header("Stock", _wStock))];
                        case 'condition':   return [DataColumn(label: _header("Condition", _wCondition))];
                        case 'category':    return [DataColumn(label: _header("Category", _wCategory))];
                        case 'series':      return [DataColumn(label: _header("Series", _wSeries))];
                        case 'remark':      return [DataColumn(label: _header("Remark", _wRemark))];
                        case 'description': return [DataColumn(label: _header("Description", _wDescription))];
                        case 'price':
                          return [
                            DataColumn(label: _header("L1", _wL)),
                            DataColumn(label: _header("L2", _wL)),
                          ];
                      }
                      return const <DataColumn>[];
                    }).toList(),
                    DataColumn(label: _header("Actions", _wActions)),
                  ],
                  rows: pageItems.map((product) {
                    final isSelected = _selectedProducts.contains(product);
                    final isOutOfStock = product.qty == 0;

                    List<DataCell> dynamicCells = [];
                    for (final key in order) {
                      switch (key) {
                        case 'model':       dynamicCells.add(_cell(product.modelNo, _wModel)); break;
                        case 'brand':       dynamicCells.add(_cell(product.brand, _wBrand)); break;
                        case 'exwork':      dynamicCells.add(_cell(product.exWork, _wExWork)); break;
                        case 'qty':         dynamicCells.add(_intCell(product.qty, _wQty)); break;
                        case 'stock':       dynamicCells.add(_cell(product.stockStatus, _wStock)); break;
                        case 'condition':   dynamicCells.add(_cell(product.conditionStatus, _wCondition)); break;
                        case 'category':    dynamicCells.add(_cell(product.category, _wCategory)); break;
                        case 'series':      dynamicCells.add(_cell(product.series, _wSeries)); break;
                        case 'remark':      dynamicCells.add(_cell(product.remark, _wRemark)); break;
                        case 'description': dynamicCells.add(_cell(product.description, _wDescription)); break;
                        case 'price':
                          dynamicCells.addAll([
                            _intCell(_toNum(product.price.lvl1), _wL),
                            _intCell(_toNum(product.price.lvl2), _wL),
                          ]);
                          break;
                      }
                    }

                    return DataRow(
                      color: isOutOfStock ? MaterialStateProperty.all(Colors.red[100]) : null,
                      selected: isSelected,
                      onSelectChanged: (selected) {
                        setState(() {
                          if (selected == true) {
                            _selectedProducts.add(product);
                          } else {
                            _selectedProducts.remove(product);
                          }
                        });
                      },
                      cells: [
                        _cell(
                          null,
                          _wSelect,
                          childOverride: Checkbox(
                            value: isSelected,
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _selectedProducts.add(product);
                                } else {
                                  _selectedProducts.remove(product);
                                }
                              });
                            },
                          ),
                        ),
                        ...dynamicCells,
                        _cell(
                          null,
                          _wActions,
                          childOverride: Row(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              IconButton(
                                tooltip: "Edit",
                                icon: const Icon(Icons.edit, color: Colors.blue),
                                onPressed: () => widget.onEdit(product),
                              ),
                              IconButton(
                                tooltip: "Delete",
                                icon: const Icon(Icons.delete, color: Colors.red),
                                onPressed: () => widget.onDelete(product),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),

        // ===== Pagination =====
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              onPressed: _currentPage > 0 ? () => setState(() => _currentPage--) : null,
            ),
            Text("Page ${_currentPage + 1}"),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              onPressed: (_currentPage + 1) * _rowsPerPage < products.length
                  ? () => setState(() => _currentPage++)
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

// ===== Column menu (stateful inside overlay) =====
class _ColumnMenu extends StatefulWidget {
  final Map<String, bool> initialVisible;
  final Set<String> initialPinned;
  final void Function(Map<String, bool> visible, Set<String> pinned) onApply;
  final VoidCallback onClose;

  const _ColumnMenu({
    required this.initialVisible,
    required this.initialPinned,
    required this.onApply,
    required this.onClose,
  });

  @override
  State<_ColumnMenu> createState() => _ColumnMenuState();
}

class _ColumnMenuState extends State<_ColumnMenu> {
  late Map<String, bool> _visible;
  late Set<String> _pinned;

  @override
  void initState() {
    super.initState();
    _visible = Map<String, bool>.from(widget.initialVisible);
    _pinned = Set<String>.from(widget.initialPinned);
  }

  Widget _row(String key, String label) {
    final pinned = _pinned.contains(key);
    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(horizontal: 0, vertical: -2),
      title: Text(label),
      leading: Switch(
        value: _visible[key] ?? true,
        onChanged: (v) => setState(() => _visible[key] = v),
      ),
      trailing: IconButton(
        tooltip: pinned ? 'Unpin' : 'Pin left',
        icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined, size: 18),
        onPressed: () => setState(() {
          if (pinned) {
            _pinned.remove(key);
          } else {
            _pinned.add(key);
          }
        }),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Columns', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              children: [
                _row('qty', 'Qty'),
                _row('model', 'Model'),
                _row('price', 'Price (L1/L2)'),
                _row('condition', 'Condition'),
                _row('stock', 'Stock'),
                _row('brand', 'Brand'),
                _row('category', 'Category'),
                _row('series', 'Series'),
                _row('description', 'Description'),
                _row('exwork', 'ExWork'),
                _row('remark', 'Remark'),
              ],
            ),
          ),
          const Divider(height: 1),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: widget.onClose, child: const Text('Close')),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  widget.onApply(_visible, _pinned);
                  widget.onClose();
                },
                child: const Text('Apply'),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ],
      ),
    );
  }
}

// ===== Simple confirm dialog used by bulk delete =====
class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String body;
  final String confirmLabel;
  final Color? confirmColor;

  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.confirmLabel,
    this.confirmColor,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(body),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => popAfterFrame(context, false), // SAFE POP
                    child: const Text("Cancel"),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: confirmColor),
                    onPressed: () => popAfterFrame(context, true), // SAFE POP
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Keys used by overlay menu
final GlobalKey _menuBtnKey = GlobalKey();
