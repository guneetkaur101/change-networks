import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show FontFeature;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
// PDF & Printing - Add these to your pubspec.yaml
// pdf: ^3.10.8
// printing: ^5.2.1
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import 'order_matrix_api.dart';


enum MatrixTab { orders, continent, country, company, products, am }

const double _kPad = 12.0;
const double _kRadius = 14.0;
const Color _kAccent = Color(0xFF0D6EFD); // blue

const double _kDialogRadius = 22.0;
const Color _kDividerLight = Color(0xFFE9EEF5);

// ===== Access-Levels TABLE THEME (helpers) ======================
const Color _kHeaderFill = Colors.white;
const Color _kChipBlueBg = Color(0xFFE9F2FF);
const Color _kChipBlueBorder = Color(0xFFB8D4FF);
const Color _kChipGreenBg = Color(0xFFE8F6EE);
const Color _kChipGreenBorder = Color(0xFFBEE5CE);
const Color _kChipRedBg = Color(0xFFFBEAEA);
const Color _kChipRedBorder = Color(0xFFF3C2C2);
const Color _kChipGreyBg = Color(0xFFF1F3F6);
const Color _kChipGreyBorder = Color(0xFFE1E6EE);
ThemeData _cnTableTheme(BuildContext context) {
  final base = Theme.of(context);
  return base.copyWith(
    dividerTheme: DividerThemeData(
      color: _kDividerLight.withOpacity(.28),
      thickness: .6,
      space: 0,
    ),
    dataTableTheme: const DataTableThemeData(
      dividerThickness: .6,
      headingTextStyle: TextStyle(
        fontWeight: FontWeight.normal,
        color: Colors.black87,
        letterSpacing: .2,
      ),
      dataTextStyle: TextStyle(
        fontWeight: FontWeight.w600,
        color: Colors.black87,
        letterSpacing: .15,
      ),
    ),
  );
}

Widget _poCountCell(Map<String, dynamic>? extra) {
  if (extra == null || extra.isEmpty) return const Text('—');
  // Attempt to find a count-related value, falling back to the first numeric value.
  final count = extra['poCount'] ??
      extra['count'] ??
      extra.values.firstWhere((v) => v is num, orElse: () => 0);
  return Text(
    NumberFormat.decimalPattern().format(count),
    style: const TextStyle(
      fontWeight: FontWeight.w600,
      color: Colors.black87,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
  );
}

const _continentName = {
  'AF': 'Africa',
  'AN': 'Antarctica',
  'AS': 'Asia',
  'EU': 'Europe',
  'NA': 'North America',
  'OC': 'Oceania',
  'SA': 'South America',
};

class OrderMatrixPage extends StatefulWidget {
  const OrderMatrixPage({super.key});
  @override
  State<OrderMatrixPage> createState() => _OrderMatrixPageState();
}

class _OrderMatrixPageState extends State<OrderMatrixPage> {
  final _api = OrderMatrixApi();
  final _searchCtrl = TextEditingController();

  // --- Access control ---
  String _orderAccess = 'EV'; // EV | V | NA (default optimistic to EV)
  bool get _viewOnly => _orderAccess == 'V';
  bool get _noAccess => _orderAccess == 'NA';

  // top filters
  MatrixTab _tab = MatrixTab.orders;
  String _duration = '1Y';

  // condition filter (only for Continent/Country)
  String? _conditionFilter; // null = All
  final List<String> _conditionOptions = const [
    'ALL',
    'LIKE NEW',
    'NEW',
    'COMMANDO',
    'OTHER'
  ];
  // orders state
  OrdersPage? _orders;
  int _statusIndex = 0;
  // 0 All, 1 Open, 2 Partial, 3 Completed, 4 Cancel
  String? _selectedOrderId;
  OrderSummary? _selectedSummary;
  OrderDetails? _selectedOrder;
  final Map<String, String> _amNames = {}; // id -> name
  int _page = 1;

  // debounce
  Timer? _deb;
  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _deb?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      // 0) Ensure logged in and attach cookie
      final auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn || auth.cookie == null || auth.cookie!.isEmpty) {
        _snack('Please login first to access Order Matrix');
        return;
      }
      _api.setSessionCookie(auth.cookie!);

      // 1) Fetch access
      _orderAccess = await _api.getOrderAccess();
      if (!mounted) return;

      // Update the UI to reflect the fetched access level
      setState(() {});

      if (_noAccess) {
        // Hard block: show one-shot dialog
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Access denied'),
            content:
            const Text('You do not have access to Order Matrix (access=NA).'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('OK'))
            ],
          ),
        );
        // Optional: Navigator.of(context).pop(); // leave the screen
        return;
      }

      // 2) Proceed with the normal boot flow
      final ams = await _api.getAccountManagers();
      if (!mounted) return;
      for (final am in ams) {
        _amNames[am.id] = am.name;
      }
      await _loadOrders(); // initial fetch
    } catch (e) {
      _snack('Init failed: $e');
    }
  }

  Future<void> _loadOrders({String? search, bool keepSelection = false}) async {
    final pageResp =
    await _api.getOrders(page: _page, pageSize: 50, search: search);
    if (!mounted) return;
    setState(() {
      _orders = pageResp;
      if (!keepSelection) {
        _selectedSummary =
        pageResp.orders.isNotEmpty ? pageResp.orders.first : null;
        _selectedOrderId = _selectedSummary?.id;
        _selectedOrder = null;
      }
    });
    if (_selectedOrderId != null) {
      final d = await _api.getOrderDetails(_selectedOrderId!);
      if (mounted) setState(() => _selectedOrder = d);
    }
  }

  Widget _hairline() =>
      const Divider(height: 1, thickness: .4, color: _kDividerLight);
  @override
  Widget build(BuildContext context) {
    final buttonStyle = FilledButton.styleFrom(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8.0),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        titleSpacing: 8,
        title: const Text('Order Matrix'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              style: buttonStyle,
              onPressed: _viewOnly
                  ? null
                  : () async {
                final created = await showDialog<bool>(
                  context: context,
                  builder: (_) => AddPoDialog(api: _api, isViewOnly: _viewOnly),
                );

                if (created == true) {
                  _snack('PO created successfully');
                  await _loadOrders(search: _searchCtrl.text.trim());
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('Add PO'),
            ),
          ),
        ],
      ),
      body: _noAccess
          ? const Center(child: Text('Access Denied'))
          : Column(
        children: [
          _topToolbar(),
          Expanded(
            child: switch (_tab) {
              MatrixTab.orders => _ordersMasterDetail(),
              MatrixTab.continent => _groupGrid(
                  title: 'By Continent',
                  columnTitle: 'CONTINENT',
                  loader: () => _api.getContinentDetails(
                    duration: _duration,
                    search: _searchCtrl.text,
                    condition: _conditionFilter,
                  )),
              MatrixTab.country => _groupGrid(
                  title: 'By Country',
                  columnTitle: 'COUNTRY',
                  loader: () => _api.getCountryDetails(
                    duration: _duration,
                    search: _searchCtrl.text,
                    condition: _conditionFilter,
                  )),
              MatrixTab.company => _groupGrid(
                  title: 'By Company',
                  columnTitle: 'COMPANY',
                  loader: () => _api.getCompanyDetails(
                    duration: _duration,
                    condition: _conditionFilter,
                  )),
              MatrixTab.products => _groupGrid(
                  title: 'By Product',
                  columnTitle: 'PRODUCT',
                  loader: () => _api.getProductDetails(
                    duration: _duration,
                    search: _searchCtrl.text,
                    condition: _conditionFilter,
                  )),
              MatrixTab.am => _groupGrid(
                  title: 'By Account Manager',
                  columnTitle: 'ACCOUNT MANAGER',
                  loader: () => _api.getAmDetails(
                    duration: _duration,
                    condition: _conditionFilter,
                  )),
            },
          ),
        ],
      ),
    );
  }

  Widget _topToolbar() {
    final inputBorder = OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _kDividerLight));
    final dropdownBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(_kRadius),
      borderSide: const BorderSide(color: _kDividerLight),
    );
    final showDuration = _tab != MatrixTab.orders;
    ButtonStyle segStyle = ButtonStyle(
      backgroundColor: MaterialStateProperty.resolveWith((states) {
        if (states.contains(MaterialState.selected))
          return _kAccent.withOpacity(.12);
        return Colors.transparent;
      }),
      foregroundColor: MaterialStateProperty.resolveWith((states) {
        if (states.contains(MaterialState.selected)) return _kAccent;
        return null;
      }),
      side: MaterialStateProperty.resolveWith((states) {
        return BorderSide(
          color: states.contains(MaterialState.selected)
              ? _kAccent
              : Colors.black26,
        );
      }),
      visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
    );
    final buttonStyle = FilledButton.styleFrom(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8.0),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(_kPad, 10, _kPad, 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520.0),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: switch (_tab) {
                  MatrixTab.orders => 'Search company / country…',
                  MatrixTab.products => 'Search part code…',
                  MatrixTab.country => 'Search country…',
                  MatrixTab.continent => 'Search continent…',
                  _ => 'Search…',
                },
                prefixIcon: const Icon(Icons.search),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Apply search',
                      onPressed: _applySearch,
                      icon: const Icon(Icons.tune),
                    ),
                    if (_searchCtrl.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear',
                        onPressed: () {
                          _searchCtrl.clear();
                          _applySearch();
                        },
                        icon: const Icon(Icons.clear),
                      ),
                  ],
                ),
                isDense: true,
                border: inputBorder,
                enabledBorder: inputBorder,
                focusedBorder: inputBorder.copyWith(
                    borderSide: const BorderSide(color: _kAccent)),
              ),
              onChanged: (_) {
                _deb?.cancel();
                _deb = Timer(const Duration(milliseconds: 400), _applySearch);
              },
              onSubmitted: (_) => _applySearch(),
            ),
          ),
          if (_tab != MatrixTab.orders)
            ConstrainedBox(
              constraints: const BoxConstraints.tightFor(width: 220),
              child: DropdownButtonFormField<String>(
                value: _conditionFilter ?? 'ALL',
                items: _conditionOptions
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) {
                  setState(() {
                    _conditionFilter = (v == null || v == 'ALL') ? null : v;
                  });
                },
                isDense: true,
                decoration: InputDecoration(
                  labelText: 'Condition',
                  border: dropdownBorder,
                  enabledBorder: dropdownBorder,
                  focusedBorder: dropdownBorder.copyWith(
                    borderSide: const BorderSide(color: _kAccent),
                  ),
                ),
              ),
            ),
          if (showDuration) const SizedBox(width: 8),
          if (showDuration)
            for (final d in const ['1M', '3M', '1Y', '3Y'])
              ChoiceChip(
                label: Text(d),
                selected: _duration == d,
                onSelected: (_) => setState(() => _duration = d),
                showCheckmark: false,
                shape: const StadiumBorder(),
                visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
                labelStyle: TextStyle(
                  fontWeight:
                  _duration == d ? FontWeight.w700 : FontWeight.w500,
                  color: _duration == d ? _kAccent : Colors.black87,
                ),
                selectedColor: _kAccent.withOpacity(.12),
                backgroundColor: Colors.grey.shade100,
                side: BorderSide(
                    color: _duration == d ? _kAccent : Colors.black26),
              ),
          const SizedBox(width: 12),
          SegmentedButton<MatrixTab>(
            segments: const [
              ButtonSegment(value: MatrixTab.orders, label: Text('All')),
              ButtonSegment(
                  value: MatrixTab.continent, label: Text('Continent')),
              ButtonSegment(value: MatrixTab.country, label: Text('Country')),
              ButtonSegment(value: MatrixTab.company, label: Text('Company')),
              ButtonSegment(
                  value: MatrixTab.products, label: Text('Products')),
              ButtonSegment(value: MatrixTab.am, label: Text('AM')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) {
              final newTab = s.first;
              setState(() {
                _tab = newTab;
                if (newTab == MatrixTab.orders) {
                  _conditionFilter = null;
                }
              });
            },
            showSelectedIcon: false,
            style: segStyle,
          ),
          FilledButton.icon(
              style: buttonStyle,
              onPressed: _applySearch,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh')),
        ],
      ),
    );
  }

  Widget _ordersMasterDetail() {
    if (_orders == null) return const Center(child: CircularProgressIndicator());
    final list = switch (_statusIndex) {
      0 => _orders!.orders,
      1 => _orders!.orders.where((o) => o.orderStatus == 'Open').toList(),
      2 => _orders!.orders.where((o) => o.orderStatus == 'Partial').toList(),
      3 => _orders!.orders.where((o) => o.orderStatus == 'Completed').toList(),
      4 => _orders!.orders.where((o) {
        final s = o.orderStatus.toLowerCase();
        return s == 'cancel' || s == 'cancelled' || s == 'canceled';
      }).toList(),
      _ => _orders!.orders,
    };

    final labels = const ['All', 'Open', 'Partial', 'Completed', 'Cancel'];
    return Row(
      children: [
        SizedBox(
          width: 500,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _statusTabs(labels),
              _hairline(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _kPad),
                child: Row(
                  children: [
                    Text(
                        'Page ${_orders?.currentPage ?? 1} / ${_orders?.totalPages ?? 1}'),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Prev',
                      onPressed: (_orders?.currentPage ?? 1) > 1
                          ? () {
                        setState(() => _page--);
                        _loadOrders(
                            search: _searchCtrl.text,
                            keepSelection: true);
                      }
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Next',
                      onPressed: (_orders != null &&
                          _orders!.currentPage < _orders!.totalPages)
                          ? () {
                        setState(() => _page++);
                        _loadOrders(
                            search: _searchCtrl.text,
                            keepSelection: true);
                      }
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const Center(child: Text('No orders'))
                    : ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, __) => _hairline(),
                  itemBuilder: (_, i) {
                    final o = list[i];
                    final sel = o.id == _selectedOrderId;

                    return ListTile(
                      isThreeLine: false,
                      minVerticalPadding: 8,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      selected: sel,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      selectedTileColor: _kAccent.withOpacity(.06),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              o.companyName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _fmtMoney(o.currency, o.grandTotal),
                            style: const TextStyle(
                                fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      subtitle: Row(
                        children: [
                          _pill(o.country),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _amNames[o.assignedTo] ?? 'N/A',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      trailing: _statusChip(o.orderStatus),
                      onTap: () async {
                        setState(() {
                          _selectedOrderId = o.id;
                          _selectedSummary = o;
                          _selectedOrder = null;
                        });
                        try {
                          final d = await _api.getOrderDetails(o.id);
                          if (mounted) setState(() => _selectedOrder = d);
                        } catch (e) {
                          _snack('Load details failed: $e');
                        }
                      },
                    );
                  },
                ),
              ),
              Container(
                padding:
                const EdgeInsets.symmetric(horizontal: _kPad, vertical: 10),
                alignment: Alignment.centerRight,
                child: Text(
                  'Total  ${_fmtMoney(_selectedSummary?.currency ?? "USD", list.fold<double>(0, (p, e) => p + e.grandTotal))}',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium!
                      .copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, thickness: 0.4, color: _kDividerLight),
        Expanded(
          child: _selectedOrder == null
              ? const Center(child: CircularProgressIndicator())
              : _detailCardCompact(_selectedOrder!),
        ),
      ],
    );
  }

  Widget _statusTabs(List<String> labels) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kPad, vertical: 8),
      child: Row(
        children: [
          for (int i = 0; i < labels.length; i++) ...[
            InkWell(
              onTap: () => setState(() => _statusIndex = i),
              child: Padding(
                padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      labels[i],
                      style: TextStyle(
                        fontWeight: _statusIndex == i
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _statusIndex == i ? Colors.black : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 2,
                      width: 38,
                      color: _statusIndex == i ? _kAccent : Colors.transparent,
                    ),
                  ],
                ),
              ),
            ),
            if (i < labels.length - 1) const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _detailCardCompact(OrderDetails d) {
    final h = d.head;
    final company = _selectedSummary?.companyName ?? '';
    final currency = _selectedSummary?.currency ?? h.currency;
    final DateTime? orderDate = _selectedSummary?.orderAt;
    final s = (_selectedSummary?.orderStatus ?? '').toLowerCase();
    final isCancelled = s == 'cancel' || s == 'cancelled' || s == 'canceled';
    const regularTextStyle = TextStyle(
        fontWeight: FontWeight.normal,
        fontFeatures: [FontFeature.tabularFigures()]);
    return Padding(
      padding: const EdgeInsets.all(_kPad),
      child: Card(
        elevation: 0,
        surfaceTintColor: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: _kDividerLight, width: 0.4),
          borderRadius: BorderRadius.circular(_kRadius),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(_kPad, _kPad, _kPad, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          company,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          h.orderNo,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (orderDate != null)
                          Text(
                            'Order Date: ${DateFormat('d MMM yyyy').format(orderDate.toLocal())}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black54),
                          ),
                      ],
                    ),
                  ),
                  _PaymentStatusDropdown(
                    initial: h.paymentStatus,
                    onChanged: _viewOnly
                        ? null
                        : (v) async {
                      if (_selectedOrderId == null) return;
                      try {
                        await _api.updatePaymentStatus(
                            orderId: _selectedOrderId!,
                            paymentStatus: v);
                        _snack('Status updated to $v');
                        setState(() {
                          if (_selectedOrder != null) {
                            _selectedOrder = _selectedOrder!.copyWith(
                              head: _selectedOrder!.head
                                  .copyWith(paymentStatus: v),
                            );
                          }
                          if (_selectedSummary != null) {
                            _selectedSummary = _selectedSummary!
                                .copyWith(paymentStatus: v);
                          }
                        });
                        await _loadOrders(
                            search: _searchCtrl.text.trim(),
                            keepSelection: true);
                      } catch (e) {
                        _snack('Update failed: $e');
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  ActionsMenu(
                    isCancelled: isCancelled,
                    onEdit: (_selectedOrderId == null || _viewOnly)
                        ? null
                        : () async {
                      final updated = await showDialog<bool>(
                        context: context,
                        builder: (_) => AddPoDialog(
                          api: _api,
                          orderIdToEdit: _selectedOrderId,
                          isViewOnly: _viewOnly,
                        ),
                      );
                      if (updated == true) {
                        _snack('PO updated successfully');
                        await _loadOrders(
                            search: _searchCtrl.text.trim(),
                            keepSelection: true);
                      }
                    },
                    onShipment: (_selectedOrderId == null || isCancelled || _viewOnly)
                        ? null
                        : () async {
                      try {
                        final fullOrderData =
                        await _api.getOrderFull(_selectedOrderId!);
                        if (!mounted) return;
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (_) => AddShipmentDialog(
                            api: _api,
                            orderId: _selectedOrderId!,
                            orderDetails: _selectedOrder!,
                            fullOrderData: fullOrderData,
                            isViewOnly: _viewOnly,
                          ),
                        );
                        if (ok == true) {
                          _snack('Shipment saved');
                          await _loadOrders(
                              search: _searchCtrl.text.trim(),
                              keepSelection: true);
                        }
                      } catch (e) {
                        _snack('Could not open shipment dialog: $e');
                      }
                    },
                    onPrint:
                    _selectedOrderId == null ? null : _printInvoice,
                    onCancel: (_selectedOrderId == null || isCancelled || _viewOnly)
                        ? null
                        : () async {
                      final yes = await _confirm('Cancel this order?',
                          'Status will be set to Cancel.');
                      if (!yes) return;
                      try {
                        await _api.changeOrderStatus(
                            orderId: _selectedOrderId!,
                            orderStatus: 'Cancel');
                        await _loadOrders(
                            search: _searchCtrl.text.trim(),
                            keepSelection: true);
                        _snack('Order cancelled');
                      } catch (e) {
                        _snack('Cancel failed: $e');
                      }
                    },
                    onReopen: (_selectedOrderId == null || !isCancelled || _viewOnly)
                        ? null
                        : () async {
                      try {
                        await _api.changeOrderStatus(
                            orderId: _selectedOrderId!,
                            orderStatus: 'Open');
                        await _loadOrders(
                            search: _searchCtrl.text.trim(),
                            keepSelection: true);
                        _snack('Order reopened');
                      } catch (e) {
                        _snack('Reopen failed: $e');
                      }
                    },
                    onDelete: (_selectedOrderId == null || _viewOnly)
                        ? null
                        : () async {
                      final yes = await _confirm('Delete this order?',
                          'This cannot be undone.');
                      if (!yes) return;
                      try {
                        await _api.deleteOrder(_selectedOrderId!);
                        await _loadOrders(search: _searchCtrl.text.trim());
                        _snack('Order deleted');
                      } catch (e) {
                        _snack('Delete failed: $e');
                      }
                    },
                  ),
                ],
              ),
            ),
            _hairline(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _kPad, vertical: 8),
              child: FutureBuilder<ShipmentHeader>(
                future: _selectedOrderId == null
                    ? null
                    : _api.getShipmentHeader(_selectedOrderId!),
                builder: (context, snap) {
                  final title = Text('Shipment Order',
                      style: Theme.of(context).textTheme.titleMedium);

                  if (snap.connectionState != ConnectionState.done) {
                    return Row(children: [
                      Expanded(child: title),
                      const SizedBox(width: 8),
                      const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                    ]);
                  }
                  if (snap.hasError || snap.data == null) {
                    return Row(children: [
                      Expanded(child: title),
                      Text('—', style: TextStyle(color: Colors.red.shade600))
                    ]);
                  }

                  final h = snap.data!;
                  String right = '${h.count} - ${_fmtMoney(currency, h.total)}';
                  if (h.lastDate != null) {
                    right +=
                    '  -  (${DateFormat('d MMM yyyy').format(h.lastDate!.toLocal())})';
                  }
                  return Row(
                    children: [
                      Expanded(child: title),
                      Text(right,
                          style: TextStyle(color: Colors.red.shade600)),
                    ],
                  );
                },
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(_kPad),
                child: _HvScrollableTable(
                  table: Theme(
                    data: _cnTableTheme(context),
                    child: DataTable(
                      headingRowHeight: 42,
                      dataRowMinHeight: 42,
                      dataRowMaxHeight: 46,
                      horizontalMargin: 12,
                      columnSpacing: 18,
                      headingTextStyle: const TextStyle(
                          fontWeight: FontWeight.w800, color: Colors.black87),
                      columns: const [
                        DataColumn(label: Text('#')),
                        DataColumn(label: Text('PRODUCT CODE')),
                        DataColumn(label: Text('QTY')),
                        DataColumn(label: Text('UNIT PRICE')),
                        DataColumn(label: Text('LINE PRICE')),
                        DataColumn(label: Text('STATUS')),
                        DataColumn(label: Text('PENDING')),
                      ],
                      rows: [
                        for (int i = 0; i < d.lines.length; i++)
                          DataRow(cells: [
                            DataCell(Text('${i + 1}')),
                            DataCell(Text(d.lines[i].partCode)),
                            DataCell(Text('${d.lines[i].orderQty}',
                                style: regularTextStyle)),
                            DataCell(
                                Text(_fmtMoney(currency, d.lines[i].unitPrice),
                                    style: regularTextStyle)),
                            DataCell(
                                Text(_fmtMoney(currency, d.lines[i].linePrice),
                                    style: regularTextStyle)),
                            DataCell(Icon(
                              d.lines[i].orderQty - d.lines[i].shipmentQty <= 0
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank,
                              size: 18,
                              color: Colors.green.shade600,
                            )),
                            DataCell(Text(
                                '${d.lines[i].orderQty - d.lines[i].shipmentQty}',
                                style: regularTextStyle)),
                          ]),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Container(
              padding:
              const EdgeInsets.symmetric(horizontal: _kPad, vertical: 10),
              decoration: const BoxDecoration(
                border:
                Border(top: BorderSide(color: _kDividerLight, width: 0.4)),
              ),
              child: Row(
                children: [
                  _infoChip(
                      'Shipping : ${_fmtMoney(currency, h.shipmentAmount)}'),
                  const SizedBox(width: 16),
                  _infoChip('VAT (${h.vatPct.toStringAsFixed(0)}%) : '
                      '${_fmtMoney(currency, h.vatAmount)}'),
                  const Spacer(),
                  Text(
                    'Total : ${_fmtMoney(currency, h.grandTotal)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupGrid({
    required String title,
    required String columnTitle,
    required Future<List<GroupRow>> Function() loader,
  }) {
    return FutureBuilder<List<GroupRow>>(
      future: loader(),
      builder: (_, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text('Error: ${snap.error}'));
        }
        final rows = snap.data ?? const [];
        final totalQty = rows.fold(
            0.0, (p, e) => p + (e.qty.isFinite ? e.qty : 0.0));
        final totalVal = rows.fold(
            0.0, (p, e) => p + (e.value.isFinite ? e.value : 0.0));

        return Padding(
          padding: const EdgeInsets.all(_kPad),
          child: Card(
            elevation: 0,
            surfaceTintColor: Colors.white,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: _kDividerLight, width: 0.4),
              borderRadius: BorderRadius.circular(_kRadius),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                // Header bar like the reference (subtle)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(_kPad, _kPad, _kPad, 8),
                  color: _kHeaderFill,
                  child: Row(
                    children: [
                      Text(title,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium!
                              .copyWith(
                              fontWeight: FontWeight.w800,
                              color: Colors.black87)),
                      const Spacer(),
                      Text('Total Qty: ${_fmtNum(totalQty)}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 16),
                      Text('Total Value: ${_fmtMoney("USD", totalVal)}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                _hairline(),

                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(_kPad),
                    child: Theme(
                      data: _cnTableTheme(context),
                      child: _HvScrollableTable(
                        table: DataTable(
                          // compact + airy like Access Levels
                          headingRowHeight: 42,
                          dataRowMinHeight: 42,
                          dataRowMaxHeight: 46,
                          horizontalMargin: 12,
                          columnSpacing: 18,
                          columns: [
                            const DataColumn(label: Text('#')),
                            DataColumn(label: Text(columnTitle)),
                            const DataColumn(label: Text('PO COUNT')),
                            const DataColumn(label: Text('QTY')),
                            const DataColumn(label: Text('QTY%')),
                            const DataColumn(label: Text('VALUE')),
                            const DataColumn(label: Text('VALUE%')),
                          ],
                          rows: [
                            for (int i = 0; i < rows.length; i++)
                              _groupRow(
                                  i, rows[i], totalQty, totalVal, columnTitle),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  DataRow _groupRow(
      int i, GroupRow r, double totalQty, double totalVal, String columnTitle) {
    final qPct = totalQty > 0
        ? (r.qty / totalQty).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final vPct =
    totalVal > 0 ? (r.value / totalVal).clamp(0.0, 1.0).toDouble() : 0.0;
    const numStyle = TextStyle(
        fontWeight: FontWeight.w600,
        color: Colors.black87,
        fontFeatures: [FontFeature.tabularFigures()]);
    const titleStyle =
    TextStyle(fontWeight: FontWeight.w800, color: Colors.black87);

    final String titleText;
    final up = r.title.toUpperCase();
    if (_continentName.containsKey(up)) {
      titleText = _continentName[up]!;
    } else if (columnTitle == 'ACCOUNT MANAGER') {
      titleText = _amNames[r.title] ?? 'N/A';
    } else {
      titleText = r.title.isEmpty ? 'N/A' : r.title;
    }

    return DataRow(
      cells: [
        DataCell(Text('${i + 1}')),
        DataCell(
            Text(titleText, style: titleStyle, overflow: TextOverflow.ellipsis)),
        DataCell(_poCountCell(r.extra)),
        DataCell(Text(_fmtNum(r.qty), style: numStyle)),
        DataCell(_meter(qPct, label: '${(qPct * 100).toStringAsFixed(0)}%')),
        DataCell(Text(_fmtMoney("USD", r.value), style: numStyle)),
        DataCell(_meter(vPct, label: '${(vPct * 100).toStringAsFixed(0)}%')),
      ],
    );
  }

  String _fmtNum(num v) => NumberFormat.decimalPattern().format(v);
  String _fmtMoney(String currency, num v) =>
      '${_currencySymbol(currency)} ${NumberFormat.currency(symbol: '', decimalDigits: v is int ? 0 : 2).format(v)}';
  String _currencySymbol(String c) {
    switch (c.toUpperCase()) {
      case 'USD':
        return r'$';
      case 'EUR':
        return '€';
      case 'GBP':
        return '£';
      case 'AED':
        return 'AED';
      default:
        return c.toUpperCase();
    }
  }

  Widget _pill(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: _kAccent.withOpacity(.1),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(text, style: const TextStyle(fontSize: 12)),
  );
  Widget _infoChip(String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8)),
    child: Text(t),
  );
  Widget _statusChip(String status) {
    final col = switch (status.toLowerCase()) {
      'open' => Colors.blue.shade100,
      'partial' => Colors.orange.shade100,
      'completed' => Colors.green.shade100,
      'cancel' => Colors.red.shade100,
      _ => Colors.grey.shade200,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration:
      BoxDecoration(color: col, borderRadius: BorderRadius.circular(20)),
      child: Text(status, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
  }

  Widget _meter(double fraction, {String? label}) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 120.0, maxWidth: 180.0),
      child: Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: fraction.isFinite ? fraction : 0.0,
                minHeight: 8,
                backgroundColor: Colors.grey.shade200,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 42,
            child: Text(
              label ?? '',
              textAlign: TextAlign.right,
              style:
              const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  Future<bool> _confirm(String title, String body) async {
    return (await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('No')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Yes')),
        ],
      ),
    )) ??
        false;
  }

  Future<void> _printInvoice() async {
    if (_selectedOrderId == null) return;
    try {
      final data = await _api.getInvoiceData(orderId: _selectedOrderId!);
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => InvoicePreviewDialog(data: data),
      );
    } catch (e) {
      _snack('Invoice fetch failed: $e');
    }
  }

  void _applySearch() async {
    setState(() => _page = 1);
    if (_tab == MatrixTab.orders) {
      try {
        await _loadOrders(search: _searchCtrl.text.trim());
      } catch (e) {
        _snack('Search failed: $e');
      }
    } else {
      setState(() {});
    }
  }
}

class _HvScrollableTable extends StatefulWidget {
  final Widget table;
  const _HvScrollableTable({required this.table});

  @override
  State<_HvScrollableTable> createState() => _HvScrollableTableState();
}

class _HvScrollableTableState extends State<_HvScrollableTable> {
  final _verticalScrollController = ScrollController();

  @override
  void dispose() {
    _verticalScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _verticalScrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _verticalScrollController,
        child: LayoutBuilder(
          builder: (_, c) {
            final minW =
            (c.maxWidth - (_kPad * 2)).clamp(600.0, double.infinity);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: minW),
                child: widget.table,
              ),
            );
          },
        ),
      ),
    );
  }
}

enum _Act { edit, shipment, print, cancel, reopen, delete }

class ActionsMenu extends StatelessWidget {
  final VoidCallback? onEdit, onShipment, onPrint, onCancel, onReopen, onDelete;
  final bool isCancelled;
  const ActionsMenu({
    super.key,
    this.onEdit,
    this.onShipment,
    this.onPrint,
    this.onCancel,
    this.onReopen,
    this.onDelete,
    this.isCancelled = false,
  });
  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_Act>(
      tooltip: 'Actions',
      icon: const Icon(Icons.more_horiz),
      onSelected: (value) async {
        switch (value) {
          case _Act.edit:
            onEdit?.call();
            break;
          case _Act.shipment:
            onShipment?.call();
            break;
          case _Act.print:
            onPrint?.call();
            break;
          case _Act.cancel:
            onCancel?.call();
            break;
          case _Act.reopen:
            onReopen?.call();
            break;
          case _Act.delete:
            onDelete?.call();
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _Act.edit,
          enabled: onEdit != null,
          child: const ListTile(
            dense: true,
            leading: Icon(Icons.edit_outlined),
            title: Text('Edit PO'),
          ),
        ),
        PopupMenuItem(
          value: _Act.shipment,
          enabled: onShipment != null,
          child: const ListTile(
            dense: true,
            leading: Icon(Icons.local_shipping_outlined),
            title: Text('Add Shipment'),
          ),
        ),
        PopupMenuItem(
          value: _Act.print,
          enabled: onPrint != null,
          child: const ListTile(
            dense: true,
            leading: Icon(Icons.print_outlined),
            title: Text('Print Invoice'),
          ),
        ),
        const PopupMenuDivider(),
        if (!isCancelled)
          PopupMenuItem(
            value: _Act.cancel,
            enabled: onCancel != null,
            child: const ListTile(
              dense: true,
              leading: Icon(Icons.close_outlined),
              title: Text('Cancel Order'),
            ),
          )
        else
          PopupMenuItem(
            value: _Act.reopen,
            enabled: onReopen != null,
            child: const ListTile(
              dense: true,
              leading: Icon(Icons.undo),
              title: Text('Open Order'),
            ),
          ),
        PopupMenuItem(
          value: _Act.delete,
          enabled: onDelete != null,
          child: const ListTile(
            dense: true,
            leading: Icon(Icons.delete_outline),
            title: Text('Delete Order'),
          ),
        ),
      ],
    );
  }
}

class _PaymentStatusDropdown extends StatefulWidget {
  const _PaymentStatusDropdown({
    this.initial,
    this.onChanged,
  });
  final String? initial;
  final ValueChanged<String>? onChanged;

  @override
  State<_PaymentStatusDropdown> createState() => _PaymentStatusDropdownState();
}

class _PaymentStatusDropdownState extends State<_PaymentStatusDropdown> {
  static const _statuses = <String>['Pending', 'Prepay', 'Partial', 'Received'];
  late String value;

  @override
  void initState() {
    super.initState();
    final start = (widget.initial ?? '').trim();
    value = _statuses.contains(start) ? start : 'Pending';
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints.tightFor(width: 160),
      child: DropdownButtonFormField<String>(
        value: value,
        isDense: true,
        onChanged: widget.onChanged == null ? null : (v) {
          if (v == null) return;
          setState(() => value = v);
          widget.onChanged!(v);
        },
        items: _statuses
            .map((s) => DropdownMenuItem(value: s, child: Text(s)))
            .toList(),
        decoration: InputDecoration(
          isDense: true,
          contentPadding:
          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(_kRadius)),
        ),
      ),
    );
  }
}

class AddShipmentDialog extends StatefulWidget {
  final OrderMatrixApi api;
  final String orderId;
  final OrderDetails orderDetails;
  final Map<String, dynamic> fullOrderData;
  final bool isViewOnly;
  const AddShipmentDialog({super.key, required this.api, required this.orderId, required this.orderDetails, required this.fullOrderData, this.isViewOnly = false});
  @override
  State<AddShipmentDialog> createState() => _AddShipmentDialogState();
}

class _AddShipmentDialogState extends State<AddShipmentDialog> {
  final _formKey = GlobalKey<FormState>();
  String? _exWork;
  String? _currency;
  final _ciCtrl = TextEditingController();
  DateTime _date = DateTime.now();
  final _remarkCtrl = TextEditingController();
  OrderLine? _selectedLine;
  final _shipQtyCtrl = TextEditingController();
  final _serialCtrl = TextEditingController();
  final _shipAmountCtrl = TextEditingController(text: '0');
  final _vatPctCtrl = TextEditingController(text: '0');
  final _grandTotalCtrl = TextEditingController(text: '0');
  final _payTermsCtrl = TextEditingController();
  final _deliverToCtrl = TextEditingController();
  final _shipDetailsCtrl = TextEditingController();
  final _vatDetailsCtrl = TextEditingController();
  final _equivalentCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _packingCtrl = TextEditingController();
  final _serialNumberCtrl = TextEditingController(text: 'NETWORKING HARDWARE');
  final _hsCodeCtrl = TextEditingController();
  final _warrantyCtrl = TextEditingController();
  final _cooCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _currency = widget.orderDetails.head.currency;
    _shipAmountCtrl.addListener(_recalcGrand);
    _vatPctCtrl.addListener(_recalcGrand);
    _shipQtyCtrl.addListener(_recalcGrand);
  }

  @override
  void dispose() {
    for (final c in [
      _ciCtrl,
      _remarkCtrl,
      _shipQtyCtrl,
      _serialCtrl,
      _shipAmountCtrl,
      _vatPctCtrl,
      _grandTotalCtrl,
      _payTermsCtrl,
      _deliverToCtrl,
      _shipDetailsCtrl,
      _vatDetailsCtrl,
      _equivalentCtrl,
      _notesCtrl,
      _packingCtrl,
      _serialNumberCtrl,
      _hsCodeCtrl,
      _warrantyCtrl,
      _cooCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _recalcGrand() {
    final unitPrice = (_selectedLine?.unitPrice ?? 0);
    final shipQty = double.tryParse(_shipQtyCtrl.text) ?? 0;
    final shipAmt = double.tryParse(_shipAmountCtrl.text) ?? 0;
    final vatPct = double.tryParse(_vatPctCtrl.text) ?? 0;

    final lineTotal = unitPrice * shipQty;
    final subtotal = lineTotal + shipAmt;
    final vat = subtotal * (vatPct / 100.0);
    _grandTotalCtrl.text = (subtotal + vat).toStringAsFixed(2);
    if (mounted) setState(() {});
  }

  String _assignedToString(dynamic raw) {
    if (raw is String) return raw;
    if (raw is Map) {
      for (final k in ['_id', 'id', 'value']) {
        final v = raw[k];
        if (v is String && v.isNotEmpty) return v;
      }
    }
    return '';
  }

  String _idOf(dynamic x) {
    if (x is String) return x;
    if (x is Map) {
      for (final k in ['_id', 'id', 'value']) {
        final v = x[k];
        if (v is String && v.isNotEmpty) return v;
      }
    }
    return '';
  }

  List<String> _serialArrayFromCsv(String csv) => csv
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  InputDecoration _dec(String label) {
    final borderStyle = OutlineInputBorder(
      borderRadius: BorderRadius.circular(_kRadius),
      borderSide: const BorderSide(color: _kDividerLight, width: 1.0),
    );
    return InputDecoration(
      labelText: label,
      isDense: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      border: borderStyle,
      enabledBorder: borderStyle,
      focusedBorder: borderStyle.copyWith(
        borderSide: const BorderSide(color: _kAccent, width: 1.5),
      ),
    );
  }

  Widget _input(String label, TextEditingController c) =>
      TextFormField(controller: c, decoration: _dec(label), readOnly: widget.isViewOnly);
  Widget _number(String label, TextEditingController c) => TextFormField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: _dec(label),
    readOnly: widget.isViewOnly,
  );
  Widget _readOnly(String label, TextEditingController c) =>
      TextFormField(controller: c, readOnly: true, decoration: _dec(label));
  Widget _dropdown(String label, String? value, List<String> items,
      ValueChanged<String?> onChanged) =>
      DropdownButtonFormField<String>(
        value: value,
        isDense: true,
        isExpanded: true,
        items:
        items.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
        onChanged: widget.isViewOnly ? null : onChanged,
        decoration: _dec(label),
      );
  Widget _datePicker() {
    return InkWell(
      onTap: widget.isViewOnly ? null : () async {
        final picked = await showDatePicker(
          context: context,
          firstDate: DateTime(2020),
          lastDate: DateTime(2035),
          initialDate: _date,
        );
        if (picked != null) setState(() => _date = picked);
      },
      child: InputDecorator(
        isFocused: false,
        decoration: _dec('Select date'),
        child: Row(
          children: [
            Text(DateFormat('dd-MM-yyyy').format(_date)),
            const Spacer(),
            const Icon(Icons.calendar_month_outlined, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final buttonStyle = FilledButton.styleFrom(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8.0),
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kDialogRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 1180,
        height: 760,
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(_kDialogRadius),
              ),
            ),
            surfaceTintColor: Colors.transparent,
            title: const Text('Add Shipment'),
            automaticallyImplyLeading: false,
            titleTextStyle: const TextStyle(
                color: _kAccent, fontSize: 20, fontWeight: FontWeight.w700),
            iconTheme: const IconThemeData(color: _kAccent),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Close')),
            ],
          ),
          body: Form(
            key: _formKey,
            child: ScrollConfiguration(
              behavior: const ScrollBehavior().copyWith(scrollbars: true),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const _SectionTitle('Shipment Details'),
                  const SizedBox(height: 8),
                  _FormGrid(children: [
                    _dropdown('Select Ex Work', _exWork, ['Dubai', 'Mumbai', 'Doha'],
                            (v) => setState(() => _exWork = v)),
                    _dropdown(
                        'Select Currency',
                        _currency,
                        ['USD', 'AED', 'EUR'],
                            (v) => setState(() => _currency = v)),
                    _input('CI #', _ciCtrl),
                    _datePicker(),
                    _input('Order remark', _remarkCtrl),
                  ]),
                  const SizedBox(height: 18),
                  const _SectionTitle('Product Details'),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<OrderLine>(
                    value: _selectedLine,
                    decoration: _dec('Select Product From PO'),
                    isDense: true,
                    isExpanded: true,
                    items: widget.orderDetails.lines
                        .map((line) => DropdownMenuItem(
                      value: line,
                      child: Text(
                          '${line.partCode}  (Order Qty: ${line.orderQty})'),
                    ))
                        .toList(),
                    onChanged: widget.isViewOnly ? null : (line) {
                      setState(() {
                        _selectedLine = line;
                        _recalcGrand();
                      });
                    },
                    validator: (v) =>
                    v == null ? 'Please select a product' : null,
                  ),
                  const SizedBox(height: 12),
                  if (_selectedLine != null) ...[
                    LayoutBuilder(builder: (_, c) {
                      int cols = c.maxWidth > 1100
                          ? 4
                          : (c.maxWidth > 760 ? 3 : 2);
                      return GridView.count(
                        crossAxisCount: cols,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio:
                        (cols == 4) ? 3.6 : (cols == 3 ? 3.2 : 4.0),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          _readOnly(
                              'Product Code',
                              TextEditingController(
                                  text: _selectedLine!.partCode)),
                          _readOnly(
                              'Unit Price',
                              TextEditingController(
                                  text: _selectedLine!.unitPrice
                                      .toStringAsFixed(2))),
                          _readOnly(
                              'QTY',
                              TextEditingController(
                                  text: _selectedLine!.orderQty.toString())),
                          _number('Shipment QTY', _shipQtyCtrl),
                          _input('Serial (comma separated)', _serialCtrl),
                          _input('HS Code', _hsCodeCtrl),
                          _input('Warranty', _warrantyCtrl),
                          _input('COO', _cooCtrl),
                          _readOnly(
                            'Line Total',
                            TextEditingController(
                              text: (_selectedLine!.unitPrice *
                                  (double.tryParse(_shipQtyCtrl.text) ??
                                      0))
                                  .toStringAsFixed(2),
                            ),
                          ),
                        ],
                      );
                    }),
                    const SizedBox(height: 12),
                  ],
                  _FormGrid(children: [
                    _number('Shipment Amount', _shipAmountCtrl),
                    _number('VAT %', _vatPctCtrl),
                    _readOnly('Grand Total', _grandTotalCtrl),
                  ]),
                  const SizedBox(height: 18),
                  const _SectionTitle('For Print Details'),
                  const SizedBox(height: 8),
                  _FormGrid(children: [
                    _input('Payment Terms', _payTermsCtrl),
                    _input('Deliver To', _deliverToCtrl),
                    _input('Shipment Details', _shipDetailsCtrl),
                    _input('Vat Details', _vatDetailsCtrl),
                    _input('Equivalent', _equivalentCtrl),
                    _input('Notes', _notesCtrl),
                    _input('Packing Details', _packingCtrl),
                    _input('Serial Number Text', _serialNumberCtrl),
                  ]),
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: buttonStyle,
                      onPressed: widget.isViewOnly ? null : _submitShipment,
                      child: const Text('Submit'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submitShipment() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final line = _selectedLine;
    if (line == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please select a product to ship.')));
      return;
    }

    final shipQty = double.tryParse(_shipQtyCtrl.text) ?? 0;
    if (shipQty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Shipment QTY must be greater than 0.')));
      return;
    }

    final shipAmt = double.tryParse(_shipAmountCtrl.text) ?? 0;
    final vatPct = double.tryParse(_vatPctCtrl.text) ?? 0;
    final lineTotal = (line.unitPrice) * shipQty;
    final subtotal = lineTotal + shipAmt;
    final vat = subtotal * (vatPct / 100.0);
    final grand = double.parse((subtotal + vat).toStringAsFixed(2));
    final full = widget.fullOrderData;
    final bankId = _idOf(full['bankId']);
    final partnerId = _idOf(full['partnerId']);
    final customerID = _idOf(full['customerID'] ?? full['customerId']);
    final assignedRaw =
        widget.fullOrderData['assignedTo'] ?? widget.fullOrderData['createdBy'];
    final assignedTo = _assignedToString(assignedRaw);
    if (assignedTo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Missing assigned admin (assignedTo).')));
      return;
    }

    final payload = {
      'orderId': widget.orderId,
      'exwork': _exWork ?? widget.fullOrderData['exwork'],
      'currency': _currency ?? widget.orderDetails.head.currency,
      'ci': _ciCtrl.text.trim(),
      'date': _date.toUtc().toIso8601String(),
      'assignedTo': assignedTo,
      'bankId': bankId,
      'customerId': customerID,
      'partnerId': partnerId,
      'customType': '',
      'deliveryTo': _deliverToCtrl.text.trim(),
      'equivalent': _equivalentCtrl.text.trim(),
      'grandTotal': grand,
      'notes': _notesCtrl.text.trim(),
      'packingDetails': _packingCtrl.text.trim(),
      'paymentTerms': _payTermsCtrl.text.trim(),
      'remark': _remarkCtrl.text.trim(),
      'shipmentAmount': shipAmt,
      'shipmentDetails': _shipDetailsCtrl.text.trim(),
      'vatDetails': _vatDetailsCtrl.text.trim(),
      'vatPercentage': vatPct,
      'serialNumber': _serialNumberCtrl.text.trim(),
      'productDetails': [
        {
          'orderProductId': line.id,
          'productCode': line.partCode,
          'qty': shipQty,
          'shipmentQty': shipQty,
          'unitPrice': line.unitPrice,
          'linePrice': lineTotal,
          'currencyRate': "",
          'description': line.description,
          'serial': _serialArrayFromCsv(_serialCtrl.text),
          'condition': line.condition,
          'category': line.category,
          'hsCode': _hsCodeCtrl.text.trim(),
          'warranty': _warrantyCtrl.text.trim(),
          'coo': _cooCtrl.text.trim(),
        }
      ],
    };
    try {
      final res = await widget.api.addShipment(payload);
      if (!mounted) return;
      if (res.success) {
        Navigator.pop(context, true);
      } else {
        final msg = (res.message.isNotEmpty ? res.message : 'Save failed');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final errorBody = e.response?.data?['message'] ?? e.message;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $errorBody')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }
}

class AddPoDialog extends StatefulWidget {
  final OrderMatrixApi api;
  final String? orderIdToEdit;
  final bool isViewOnly;
  const AddPoDialog({super.key, required this.api, this.orderIdToEdit, this.isViewOnly = false});
  @override
  State<AddPoDialog> createState() => _AddPoDialogState();
}

class _AddPoDialogState extends State<AddPoDialog> {
  final _formKey = GlobalKey<FormState>();
  List<PartnerBank> _partners = [];
  List<AccountManager> _accountManagers = [];
  bool _isLoading = true;
  PartnerBank? _selectedPartner;
  BankDetail? _selectedBank;
  CustomerOption? _selectedCustomer;
  AccountManager? _selectedAm;
  String? _exWork;
  String? _currency = 'USD';
  String? _paymentStatus = 'Pending';
  DateTime _date = DateTime.now();
  final _changeRefCtrl = TextEditingController();
  final _customerPoCtrl = TextEditingController();
  final _poNoCtrl = TextEditingController();
  final _remarkCtrl = TextEditingController();
  final _customerSearchCtrl = TextEditingController();
  List<CustomerOption> _customerResults = [];
  bool _customerBusy = false;
  Timer? _customerDeb;
  final List<_PoItem> _items = <_PoItem>[];
  final _shipmentAmountCtrl = TextEditingController(text: '0');
  final _vatPctCtrl = TextEditingController(text: '0');
  final _grandTotalCtrl = TextEditingController();
  final _payTermsCtrl = TextEditingController(text: 'Pending');
  final _deliverToCtrl = TextEditingController();
  final _shipDetailsCtrl = TextEditingController();
  final _vatDetailsCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _packingDetailsCtrl = TextEditingController();

  bool get _isEdit => widget.orderIdToEdit != null;
  @override
  void initState() {
    super.initState();
    if (widget.orderIdToEdit == null) {
      final it = _PoItem()..wireTotal();
      _items.add(it);
      _fetchInitialData();
    } else {
      _loadForEdit();
    }
    _shipmentAmountCtrl.addListener(_recalcTotals);
    _vatPctCtrl.addListener(_recalcTotals);
  }

  Future<void> _loadForEdit() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        widget.api.partnerBankDetails(),
        widget.api.getAccountManagers(),
        widget.api.getOrderFull(widget.orderIdToEdit!),
      ]);
      _partners = results[0] as List<PartnerBank>;
      _accountManagers = results[1] as List<AccountManager>;
      final data = results[2] as Map<String, dynamic>;
      _changeRefCtrl.text = data['changeRef'] ?? '';
      _customerPoCtrl.text = data['customerPO'] ?? '';
      _poNoCtrl.text = data['orderNo'] ?? '';
      _remarkCtrl.text = data['orderRemark'] ?? '';
      _currency = data['currency'] ?? 'USD';
      _paymentStatus = data['paymentStatus'] ?? 'Pending';
      _exWork = data['exWork'];
      _date = DateTime.tryParse(data['orderAt'] ?? '') ?? DateTime.now();
      _shipmentAmountCtrl.text = (data['shipmentAmount'] ?? 0).toString();
      _vatPctCtrl.text = (data['vatPercentage'] ?? 0).toString();

      final assignedToId = data['assignedTo'];
      if (assignedToId != null) {
        try {
          _selectedAm =
              _accountManagers.firstWhere((am) => am.id == assignedToId);
        } catch (e) {
          /* ignore */
        }
      }

      final customerData = data['customer'];
      if (customerData != null) {
        _selectedCustomer = CustomerOption(
            id: customerData['_id'],
            companyName: customerData['companyName'],
            country: customerData['country'],
            amName: '');
        _customerSearchCtrl.text = customerData['companyName'];
      }

      final partnerId = data['partnerId'];
      if (partnerId != null && _partners.isNotEmpty) {
        try {
          _selectedPartner =
              _partners.firstWhere((p) => p.partnerId == partnerId);
        } catch (e) {
          /* ignore */
        }
      }

      final bankId = data['bankId'];
      if (bankId != null && _selectedPartner != null) {
        try {
          _selectedBank =
              _selectedPartner!.bankDetails.firstWhere((b) => b.id == bankId);
        } catch (e) {
          /* ignore */
        }
      }

      final list = (data['productDetails'] as List?) ?? const [];
      if (list.isEmpty) {
        final it = _PoItem()..wireTotal();
        _items.add(it);
      } else {
        for (final e in list) {
          final it = _PoItem.prefilled(Map<String, dynamic>.from(e))
            ..wireTotal();
          it.line.addListener(_recalcTotals);
          _items.add(it);
        }
      }
      _recalcTotals();
    } catch (e) {
      if (mounted) _snack('Failed to prefill data: $e');
      final it = _PoItem()..wireTotal();
      _items.add(it);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _customerDeb?.cancel();
    _customerSearchCtrl.dispose();
    for (final c in [
      _changeRefCtrl,
      _customerPoCtrl,
      _poNoCtrl,
      _remarkCtrl,
      _shipmentAmountCtrl,
      _vatPctCtrl,
      _grandTotalCtrl,
      _payTermsCtrl,
      _deliverToCtrl,
      _shipDetailsCtrl,
      _vatDetailsCtrl,
      _notesCtrl,
      _packingDetailsCtrl
    ]) {
      c.dispose();
    }
    for (final item in _items) {
      item.code.dispose();
      item.desc.dispose();
      item.qty.dispose();
      item.unit.dispose();
      item.line.dispose();
    }
    super.dispose();
  }

  void _queryCustomers(String q) {
    _customerDeb?.cancel();
    _customerDeb = Timer(const Duration(milliseconds: 250), () async {
      setState(() => _customerBusy = true);
      final res = await widget.api.searchCustomers(q);
      if (!mounted) return;
      setState(() {
        _customerResults = res;
        _customerBusy = false;
      });
    });
  }

  Future<void> _fetchInitialData() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        widget.api.partnerBankDetails(),
        widget.api.getAccountManagers(),
      ]);
      if (!mounted) return;
      setState(() {
        _partners = results[0] as List<PartnerBank>;
        _accountManagers = results[1] as List<AccountManager>;
      });
    } catch (e) {
      if (mounted) _snack('Failed to load initial data: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _recalcTotals() {
    double lineItemsTotal = _items.fold(
        0.0, (prev, item) => prev + (double.tryParse(item.line.text) ?? 0.0));
    final shipment = double.tryParse(_shipmentAmountCtrl.text) ?? 0;
    final vatPct = double.tryParse(_vatPctCtrl.text) ?? 0;
    final subtotal = lineItemsTotal + shipment;
    final vatAmount = subtotal * (vatPct / 100);
    final grandTotal = subtotal + vatAmount;
    _grandTotalCtrl.text = grandTotal.toStringAsFixed(2);
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final h = size.height * 0.86;
    final w = size.width.clamp(980.0, 1280.0);
    final buttonStyle = FilledButton.styleFrom(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8.0),
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kDialogRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: w,
        height: h,
        child: Scaffold(
          backgroundColor: Colors.white,
          resizeToAvoidBottomInset: true,
          appBar: AppBar(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(_kDialogRadius),
              ),
            ),
            surfaceTintColor: Colors.transparent,
            title: Text(_isEdit ? 'Edit PO' : 'Add PO'),
            automaticallyImplyLeading: false,
            titleTextStyle: const TextStyle(
                color: _kAccent, fontSize: 20, fontWeight: FontWeight.w700),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Close')),
            ],
          ),
          body: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : Form(
            key: _formKey,
            child: ScrollConfiguration(
              behavior:
              const ScrollBehavior().copyWith(scrollbars: true),
              child: ListView(
                keyboardDismissBehavior:
                ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(16),
                children: [
                  _FormGrid(children: [
                    _input('Change Ref #', _changeRefCtrl),
                    _input('Customer PO #', _customerPoCtrl),
                    _dropdown<PartnerBank>(
                      'Select Company',
                      _selectedPartner,
                      _partners,
                          (p) => p.partnerName,
                          (p) {
                        setState(() {
                          _selectedPartner = p;
                          _selectedBank = null;
                        });
                      },
                    ),
                    _dropdown<BankDetail>(
                      'Select Company Bank',
                      _selectedBank,
                      _selectedPartner?.bankDetails ?? [],
                          (b) => b.shortName,
                          (b) => setState(() => _selectedBank = b),
                      enabled: _selectedPartner != null,
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _customerSearchCtrl,
                              decoration:
                              _dec('Search for a customer…'),
                              onChanged: _queryCustomers,
                              readOnly: widget.isViewOnly,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _iconButtons(),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Material(
                          elevation: 1,
                          color: Colors.grey.shade50,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                              MediaQuery.sizeOf(context).height *
                                  0.28,
                              minHeight: 0,
                            ),
                            child: _customerBusy
                                ? const Center(
                                child: Padding(
                                    padding: EdgeInsets.all(12),
                                    child:
                                    CircularProgressIndicator()))
                                : ListView.builder(
                              shrinkWrap: true,
                              physics:
                              const ClampingScrollPhysics(),
                              itemCount: _customerResults.length,
                              itemBuilder: (_, i) {
                                final c = _customerResults[i];
                                return ListTile(
                                  dense: true,
                                  selected:
                                  _selectedCustomer?.id ==
                                      c.id,
                                  leading: const CircleAvatar(
                                      radius: 16,
                                      child: Icon(Icons.person,
                                          size: 16)),
                                  title: Text(c.companyName,
                                      maxLines: 1,
                                      overflow:
                                      TextOverflow.ellipsis),
                                  subtitle: Text(
                                      '${c.country}${c.amName.isNotEmpty ? " | ${c.amName}" : ""}',
                                      maxLines: 1,
                                      overflow:
                                      TextOverflow.ellipsis),
                                  onTap: () {
                                    setState(() {
                                      _selectedCustomer = c;
                                      _customerSearchCtrl.text =
                                          c.companyName;
                                      _customerResults = [];
                                    });
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _FormGrid(children: [
                    _dropdown<AccountManager>(
                        'Select AM',
                        _selectedAm,
                        _accountManagers,
                            (am) => am.name,
                            (v) => setState(() => _selectedAm = v)),
                    _dropdown<String>(
                        'Select Ex Work',
                        _exWork,
                        const ['Dubai', 'Mumbai', 'Doha'],
                            (s) => s,
                            (v) => setState(() => _exWork = v)),
                    _dropdown<String>(
                        'Select Currency',
                        _currency,
                        const ['USD', 'AED', 'EUR'],
                            (s) => s,
                            (v) => setState(() => _currency = v)),
                    _input('PO #', _poNoCtrl),
                    _dropdown<String>(
                        'Payment Status',
                        _paymentStatus,
                        const [
                          'Pending',
                          'Prepay',
                          'Partial',
                          'Received'
                        ],
                            (s) => s,
                            (v) => setState(() => _paymentStatus = v)),
                    _datePicker(context),
                  ]),
                  const SizedBox(height: 12),
                  _inputWide('Order remark', _remarkCtrl),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const _SectionTitle('Product list'),
                      const Spacer(),
                      FilledButton.icon(
                        style: buttonStyle,
                        icon: const Icon(Icons.add),
                        label: const Text('Add Item'),
                        onPressed: widget.isViewOnly ? null : () {
                          setState(() {
                            final it = _PoItem()..wireTotal();
                            it.line.addListener(_recalcTotals);
                            _items.add(it);
                            _recalcTotals();
                          });
                        },
                      )
                    ],
                  ),
                  const SizedBox(height: 8),
                  Column(
                    children: [
                      for (int i = 0; i < _items.length; i++)
                        _buildProductRow(i, _items[i]),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _FormGrid(children: [
                    _number('Shipment Amount', _shipmentAmountCtrl),
                    _number('Vat %', _vatPctCtrl),
                    _readOnly('Grand Total', _grandTotalCtrl),
                  ]),
                  const SizedBox(height: 18),
                  const _SectionTitle('For Print Details'),
                  const SizedBox(height: 8),
                  _FormGrid(children: [
                    _input('Payment Terms', _payTermsCtrl),
                    _input('Deliver To', _deliverToCtrl),
                    _input('Shipment Details', _shipDetailsCtrl),
                    _input('Vat Details', _vatDetailsCtrl),
                  ]),
                  const SizedBox(height: 8),
                  _inputWide('Notes', _notesCtrl),
                  const SizedBox(height: 8),
                  _inputWide('Packing Details', _packingDetailsCtrl),
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: buttonStyle,
                      onPressed: widget.isViewOnly ? null : _submitPO,
                      child: Text(_isEdit ? 'Update' : 'Submit'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProductRow(int index, _PoItem it) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          _FormGrid(children: [
            _input('Product Code', it.code),
            _input('Description', it.desc),
            _number('QTY', it.qty),
            _number('Unit Price', it.unit),
            _readOnly('Line Total', it.line),
            _dropdown<String>(
                'Condition',
                it.condition,
                const ['LIKE NEW', 'NEW', 'COMMANDO', 'OTHER'],
                    (s) => s, (v) {
              if (v != null) setState(() => it.condition = v);
            }),
            _dropdown<String>(
                'Category',
                it.category,
                const [
                  'Camera',
                  'Switch',
                  'Wireless',
                  'Router',
                  'SFP Module',
                  'Firewall',
                  'IP Phone',
                  'Power Supply'
                ],
                    (s) => s, (v) {
              if (v != null) setState(() => it.category = v);
            }),
            Container(
              alignment: Alignment.center,
              child: IconButton(
                tooltip: 'Remove',
                onPressed: (_items.length > 1 && !widget.isViewOnly)
                    ? () {
                  setState(() {
                    final itemToRemove = _items.removeAt(index);
                    itemToRemove.code.dispose();
                    itemToRemove.desc.dispose();
                    itemToRemove.qty.dispose();
                    itemToRemove.unit.dispose();
                    itemToRemove.line.dispose();
                    _recalcTotals();
                  });
                }
                    : null,
                icon: const Icon(Icons.delete_outline,
                    color: Colors.redAccent),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Future<void> _submitPO() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_selectedPartner == null ||
        _selectedBank == null ||
        _selectedCustomer == null) {
      _snack('Please select Company, Bank, and Customer.');
      return;
    }

    final productDetails = _items.map((e) => e.toJson()).toList();
    final commonData = {
      "po": _poNoCtrl.text.trim(),
      "customerPO": _customerPoCtrl.text.trim(),
      "changeRef": _changeRefCtrl.text.trim(),
      "paymentStatus": _paymentStatus,
      "currency": _currency,
      "orderStatus": "Open",
      "shipmentAmount": double.tryParse(_shipmentAmountCtrl.text) ?? 0,
      "vatPercentage": double.tryParse(_vatPctCtrl.text) ?? 0,
      "exwork": _exWork,
      "remark": _remarkCtrl.text.trim(),
      "paymentTerms": _payTermsCtrl.text.trim(),
      "deliverTo": _deliverToCtrl.text.trim(),
      "shipmentDetails": _shipDetailsCtrl.text.trim(),
      "vatDetails": _vatDetailsCtrl.text.trim(),
      "notes": _notesCtrl.text.trim(),
      "packingDetails": _packingDetailsCtrl.text.trim(),
      "grandTotal": double.tryParse(_grandTotalCtrl.text) ?? 0,
      "date": _date.toUtc().toIso8601String(),
      "productDetails": productDetails,
    };
    try {
      if (_isEdit) {
        final updatePayload = {
          ...commonData,
          "bankId": _selectedBank!.id,
          "partnerId": _selectedPartner!.partnerId,
          "customerID": _selectedCustomer!.id,
          if (_selectedAm != null) "assignedTo": _selectedAm!.id,
        };
        await widget.api.updateOrder(
          orderId: widget.orderIdToEdit!,
          data: updatePayload,
        );
      } else {
        final addPayload = {
          ...commonData,
          "bankId": {"value": _selectedBank!.id},
          "partnerId": {"value": _selectedPartner!.partnerId},
          "customerID": {"_id": _selectedCustomer!.id},
          if (_selectedAm != null) "assignedTo": {"value": _selectedAm!.id},
        };
        await widget.api.addOrder(addPayload);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      String errorMessage = 'Save failed: $e';
      if (e is DioException && e.response?.data != null) {
        final responseData = e.response!.data;
        if (responseData is Map && responseData.containsKey('message')) {
          errorMessage = 'Save failed: ${responseData['message']}';
        }
      }
      _snack(errorMessage);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Widget _iconButtons() => Align(
    alignment: Alignment.centerLeft,
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        IconButton.filled(
          onPressed: widget.isViewOnly ? null : () {},
          icon: const Icon(Icons.edit, size: 18),
          tooltip: 'Edit customer',
        ),
      ],
    ),
  );
  InputDecoration _dec(String label) => InputDecoration(
    labelText: label,
    isDense: true,
    contentPadding:
    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(_kRadius),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(_kRadius),
      borderSide: BorderSide(color: Colors.black.withOpacity(.12)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(_kRadius),
      borderSide: const BorderSide(color: _kAccent, width: 1.2),
    ),
  );
  Widget _input(String label, TextEditingController c) => TextFormField(
      controller: c, decoration: _dec(label), readOnly: widget.isViewOnly);
  Widget _number(String label, TextEditingController c) => TextFormField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: _dec(label),
    readOnly: widget.isViewOnly,
  );
  Widget _inputWide(String label, TextEditingController c) => TextFormField(
      controller: c, decoration: _dec(label), readOnly: widget.isViewOnly);
  Widget _readOnly(String label, TextEditingController c) =>
      TextFormField(controller: c, readOnly: true, decoration: _dec(label));
  Widget _dropdown<T>(
      String label,
      T? value,
      List<T> items,
      String Function(T) display,
      ValueChanged<T?> onChanged, {
        bool enabled = true,
      }) {
    return DropdownButtonFormField<T>(
      value: value,
      isDense: true,
      isExpanded: true,
      menuMaxHeight: 320,
      items: (enabled && !widget.isViewOnly)
          ? items
          .map((e) => DropdownMenuItem(value: e, child: Text(display(e))))
          .toList()
          : null,
      onChanged: (enabled && !widget.isViewOnly) ? onChanged : null,
      decoration: _dec(label),
    );
  }

  Widget _datePicker(BuildContext context) => InkWell(
    onTap: widget.isViewOnly ? null : () async {
      final picked = await showDatePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2035),
        initialDate: _date,
      );
      if (picked != null) setState(() => _date = picked);
    },
    child: InputDecorator(
      isFocused: false,
      decoration: _dec('Select date'),
      child: Row(
        children: [
          Text(DateFormat('dd-MM-yyyy').format(_date)),
          const Spacer(),
          const Icon(Icons.calendar_month_outlined, size: 18),
        ],
      ),
    ),
  );
}

class _PoItem {
  final TextEditingController code = TextEditingController();
  final TextEditingController desc = TextEditingController();
  final TextEditingController qty = TextEditingController(text: '1');
  final TextEditingController unit = TextEditingController(text: '0');
  final TextEditingController line = TextEditingController(text: '0');
  String condition = 'LIKE NEW';
  String category = 'Camera';

  _PoItem();

  _PoItem.prefilled(Map<String, dynamic> j) {
    code.text = (j['productCode'] ?? j['partCode'] ?? '').toString();
    desc.text = (j['description'] ?? '').toString();
    qty.text = ((j['orderQty'] ?? j['qty'] ?? 1)).toString();
    unit.text = ((j['unitPrice'] ?? 0)).toString();
    final lp = (j['linePrice'] ?? 0);
    line.text = (lp is num && lp > 0
        ? lp
        : (int.tryParse(qty.text) ?? 0) *
        (double.tryParse(unit.text) ?? 0))
        .toStringAsFixed(2);
    condition = (j['conditionType'] ?? j['condition'] ?? condition).toString();
    category = (j['category'] ?? category).toString();
  }

  void wireTotal() {
    void recalc() {
      final q = int.tryParse(qty.text) ?? 0;
      final u = double.tryParse(unit.text) ?? 0.0;
      line.text = (q * u).toStringAsFixed(2);
    }

    qty.addListener(recalc);
    unit.addListener(recalc);
  }

  Map<String, dynamic> toJson() => {
    "productCode": code.text.trim(),
    "description": desc.text.trim(),
    "qty": int.tryParse(qty.text) ?? 0,
    "unitPrice": double.tryParse(unit.text) ?? 0.0,
    "linePrice": double.tryParse(line.text) ?? 0.0,
    "condition": condition,
    "category": category,
  };
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);
  @override
  Widget build(BuildContext context) {
    return Text(text,
        style: Theme.of(context)
            .textTheme
            .titleMedium!
            .copyWith(color: _kAccent, fontWeight: FontWeight.w700));
  }
}

class _FormGrid extends StatelessWidget {
  final List<Widget> children;
  const _FormGrid({required this.children});
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, c) {
      final w = c.maxWidth;
      final cols = w >= 1180
          ? 4
          : w >= 900
          ? 3
          : w >= 640
          ? 2
          : 1;
      return GridView.count(
        crossAxisCount: cols,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 4.2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: children,
      );
    });
  }
}

class InvoicePreviewDialog extends StatelessWidget {
  final Map<String, dynamic> data;
  const InvoicePreviewDialog({super.key, required this.data});
  @override
  Widget build(BuildContext context) {
    String _s(Object? v) => (v ?? '').toString();
    num _n(Object? v) {
      if (v is num) return v;
      return num.tryParse((v ?? '').toString()) ?? 0;
    }

    final order =
        data['order'] ?? data['orderData'] ?? data['orderDetails'] ?? data;
    final products = (data['productDetails'] ??
        data['orderProducts']?.first?['products'] ??
        []) as List;
    final customer = data['customer'] ?? data['customerDetails'] ?? {};
    final companyName = _s(customer['companyName']);
    final country = _s(customer['country']);
    final bank =
    (data['bank'] ?? data['bankDetails'] ?? (data['partner']?['bank'] ?? {}));
    final currency =
    _s(order['currency']).isEmpty ? 'USD' : _s(order['currency']);
    final grandTotal = _n(order['grandTotal']);
    final orderNo = _s(order['orderNo'] ?? order['po'] ?? '');
    final customerPo = _s(order['customerPO']);
    final changeRef = _s(order['changeRef']);
    final paymentStatus = _s(order['paymentStatus']);
    final orderAt = _s(order['orderAt']).isNotEmpty
        ? DateFormat('dd - MMM - yy')
        .format(DateTime.tryParse(_s(order['orderAt']))!.toLocal())
        : '';
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1250),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Proforma Invoice'),
            automaticallyImplyLeading: false,
            titleTextStyle: const TextStyle(
                color: _kAccent, fontSize: 20, fontWeight: FontWeight.w700),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close')),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Print',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => const AlertDialog(
                      content: Text('Use Ctrl/Cmd+P to print.')),
                ),
                icon: const Icon(Icons.print_outlined),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Print to PDF',
                onPressed: () => _printAsPdf(context, data),
                icon: const Icon(Icons.picture_as_pdf_outlined),
              ),
              const SizedBox(width: 6),
            ],
          ),
          body: ScrollConfiguration(
            behavior: const ScrollBehavior().copyWith(scrollbars: true),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Text('Attn: ${_s(customer['contactName'] ?? '')}'),
                          const SizedBox(height: 4),
                          Text(companyName,
                              style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                          Text(country,
                              style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text('Tel: ${_s(customer['phone'])}'),
                          Text('Fax: ${_s(customer['fax'])}'),
                          Text('Mobile: ${_s(customer['mobile'])}'),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          const Text('PROFORMA INVOICE',
                              style:
                              TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 12),
                          Table(
                            columnWidths: const {0: IntrinsicColumnWidth()},
                            defaultVerticalAlignment:
                            TableCellVerticalAlignment.middle,
                            children: [
                              TableRow(children: [
                                const Text('Invoice #:'),
                                Text(orderNo)
                              ]),
                              TableRow(children: [
                                const Text('Date:'),
                                Text(orderAt)
                              ]),
                              TableRow(children: [
                                const Text('Customer PO #:'),
                                Text(customerPo)
                              ]),
                              TableRow(children: [
                                const Text('CHANGE Ref #:'),
                                Text(changeRef)
                              ]),
                              TableRow(children: [
                                const Text('Payment Terms:'),
                                Text(paymentStatus)
                              ]),
                              TableRow(children: [
                                const Text('Acct Manager:'),
                                Text((data['amName'] ?? 'N/A'))
                              ]),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Text(
                              _s(data['partner']?['name'] ??
                                  'Change Networks LLC'),
                              textAlign: TextAlign.right,
                              style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text(_s(bank['beneficiaryAccountName'] ?? ''),
                              textAlign: TextAlign.right),
                          Text(_s(bank['bankAddress'] ?? ''),
                              textAlign: TextAlign.right),
                          Text('Tel: ${_s(bank['phone'] ?? '')}',
                              textAlign: TextAlign.right),
                          Text('Fax: ${_s(bank['fax'] ?? '')}',
                              textAlign: TextAlign.right),
                          Text(_s(bank['email'] ?? ''),
                              textAlign: TextAlign.right),
                          Text(
                              _s(data['website'] ??
                                  'www.change-networks.com'),
                              textAlign: TextAlign.right),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _table(products, currency),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 360,
                    child: Table(
                      columnWidths: const {
                        0: FlexColumnWidth(),
                        1: IntrinsicColumnWidth()
                      },
                      children: [
                        TableRow(children: [
                          const SizedBox(),
                          const SizedBox()
                        ]),
                        TableRow(
                            children: [const Text(''), const Text('\$0.00')]),
                        TableRow(children: [
                          Text('TOTAL IN $currency',
                              style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                          Text(_money(currency, grandTotal),
                              style: const TextStyle(
                                  color: Colors.green,
                                  fontWeight: FontWeight.w700))
                        ]),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('${currency.toUpperCase()} ${_amountInWords(grandTotal)}',
                    style: const TextStyle(color: Colors.green)),
                const SizedBox(height: 16),
                _notesBlock(),
                const SizedBox(height: 16),
                _bankBlock(bank),
                const SizedBox(height: 24),
                const Center(
                    child: Text(
                        'We appreciate and value your business.\nThank you for Choosing CHANGE Networks.')),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _money(String cur, num v) {
    final s = NumberFormat.currency(
        symbol: '', decimalDigits: v is int ? 0 : 2).format(v);
    switch (cur.toUpperCase()) {
      case 'USD':
        return '\$$s';
      case 'EUR':
        return '€$s';
      case 'GBP':
        return '£$s';
      case 'AED':
        return 'AED $s';
      default:
        return '$cur $s';
    }
  }

  static Widget _table(List items, String currency) {
    return Table(
      columnWidths: const {
        0: IntrinsicColumnWidth(),
        1: IntrinsicColumnWidth(),
        2: FlexColumnWidth(),
        3: IntrinsicColumnWidth(),
        4: IntrinsicColumnWidth(),
      },
      border: TableBorder.all(color: Colors.black26),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: Color(0xFFF7F7F7)),
          children: [
            _cell('#', bold: true),
            _cell('Qty', bold: true),
            _cell('Product Code / Description', bold: true),
            _cell('Unit Price', bold: true),
            _cell('Amount', bold: true),
          ],
        ),
        ...List<TableRow>.generate(items.length, (i) {
          final it = items[i] as Map<String, dynamic>;
          final pc = (it['partCode'] ?? it['productCode'] ?? '').toString();
          final desc = (it['description'] ?? '').toString();
          final qty = (it['orderQty'] ?? it['qty'] ?? 0).toString();
          final unit = it['unitPrice'] ?? 0;
          final line = it['linePrice'] ?? (unit * (num.tryParse(qty) ?? 0));
          return TableRow(children: [
            _cell('${i + 1}'),
            _cell(qty),
            _cell('$pc\n$desc'),
            _cell(_money(currency, unit)),
            _cell(_money(currency, line)),
          ]);
        }),
      ],
    );
  }

  static Widget _cell(String t, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Text(t,
        style: TextStyle(
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
  );
  static Widget _notesBlock() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: const [
      Divider(),
      Center(
          child: Text('CUSTOMER COLLECTION',
              style: TextStyle(fontWeight: FontWeight.w700))),
      SizedBox(height: 8),
      Text(
          'NOTES ON SALE: All documents necessary for import/customs clearance etc. should be asked in advance before shipment is released. No return or refund will be accepted for any reasons whatsoever due to lack/absent of any documents after the shipment.'),
      SizedBox(height: 12),
      Text(
          'Goods remain the property of CHANGE Networks until paid for in full.'),
      Text('Risk passes to buyer on delivery acceptance.'),
      Text(
          'Order subject to CHANGE Networks\' Terms and Conditions available on website www.change-networks.com'),
      Text('All used equipment if supplied is without Software Licenses.'),
      Text('Licensing is the responsibility of the end user.'),
      Text('Order cancellation will be charged 25% as re-stocking fees.'),
    ],
  );
  static Widget _bankBlock(Map bank) {
    String _s(Object? v) => (v ?? '').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const Text(
            'PLEASE SEND US WIRE TRANSFER COPY OR TT REFERENCE NO. TO ENABLE US TRACK PAYMENT.'),
        const SizedBox(height: 10),
        const Text('BANK DETAILS FOR REMITTANCE:',
            style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('Beneficiary Account Name: ${_s(bank['beneficiaryAccountName'])}'),
        Text('IBAN Mandatory: ${_s(bank['ibanMandatory'])}'),
        Text('Swift Code: ${_s(bank['swiftCode'])}'),
        Text('Bank Name: ${_s(bank['bankName'])}'),
        Text('Bank Address: ${_s(bank['bankAddress'])}'),
      ],
    );
  }

  static String _amountInWords(num v) {
    final n = v.round();
    return NumberFormat.compactCurrency(symbol: '')
        .format(n)
        .replaceAll(RegExp(r'[^0-9]'), '')
        .isEmpty
        ? '$v'
        : '${NumberFormat.decimalPattern().format(n)} Only';
  }
}

Future<void> _printAsPdf(
    BuildContext context, Map<String, dynamic> data) async {
  final doc = pw.Document();
  String s(Object? v) => (v ?? '').toString();
  num n(Object? v) {
    if (v is num) return v;
    return num.tryParse((v ?? '').toString()) ?? 0;
  }

  String money(String cur, num v) {
    final formatted = NumberFormat.currency(
        symbol: '', decimalDigits: v is int ? 0 : 2).format(v);
    switch (cur.toUpperCase()) {
      case 'USD':
        return '\$$formatted';
      case 'EUR':
        return '€$formatted';
      case 'GBP':
        return '£$formatted';
      case 'AED':
        return 'AED $formatted';
      default:
        return '$cur $formatted';
    }
  }

  final order =
      data['order'] ?? data['orderData'] ?? data['orderDetails'] ?? data;
  final products = (data['productDetails'] ??
      data['orderProducts']?.first?['products'] ??
      []) as List;
  final customer = data['customer'] ?? data['customerDetails'] ?? {};
  final bank =
  (data['bank'] ?? data['bankDetails'] ?? (data['partner']?['bank'] ?? {}));
  final currency = s(order['currency']).isEmpty ? 'USD' : s(order['currency']);
  final grandTotal = n(order['grandTotal']);
  final orderNo = s(order['orderNo'] ?? order['po'] ?? '');
  final customerPo = s(order['customerPO']);
  final changeRef = s(order['changeRef']);
  final paymentStatus = s(order['paymentStatus']);
  final orderAt = s(order['orderAt']).isNotEmpty
      ? DateFormat('dd - MMM - yy')
      .format(DateTime.tryParse(s(order['orderAt']))!.toLocal())
      : '';

  final boldStyle = pw.TextStyle(fontWeight: pw.FontWeight.bold);
  final greenStyle =
  pw.TextStyle(color: PdfColors.green, fontWeight: pw.FontWeight.bold);

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (pw.Context context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Attn: ${s(customer['contactName'] ?? '')}'),
                        pw.SizedBox(height: 4),
                        pw.Text(s(customer['companyName']), style: boldStyle),
                        pw.Text(s(customer['country']), style: boldStyle),
                        pw.SizedBox(height: 6),
                        pw.Text('Tel: ${s(customer['phone'])}'),
                        pw.Text('Fax: ${s(customer['fax'])}'),
                        pw.Text('Mobile: ${s(customer['mobile'])}'),
                      ]),
                ),
                pw.Expanded(
                  child: pw.Column(children: [
                    pw.Text('PROFORMA INVOICE',
                        style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold, fontSize: 14)),
                    pw.SizedBox(height: 12),
                    pw.Table(
                      columnWidths: {
                        0: const pw.IntrinsicColumnWidth(),
                        1: const pw.FlexColumnWidth()
                      },
                      children: [
                        pw.TableRow(children: [
                          pw.Text('Invoice #: ', style: boldStyle),
                          pw.Text(orderNo)
                        ]),
                        pw.TableRow(children: [
                          pw.Text('Date: ', style: boldStyle),
                          pw.Text(orderAt)
                        ]),
                        pw.TableRow(children: [
                          pw.Text('Customer PO #: ', style: boldStyle),
                          pw.Text(customerPo)
                        ]),
                        pw.TableRow(children: [
                          pw.Text('CHANGE Ref #: ', style: boldStyle),
                          pw.Text(changeRef)
                        ]),
                        pw.TableRow(children: [
                          pw.Text('Payment Terms: ', style: boldStyle),
                          pw.Text(paymentStatus)
                        ]),
                        pw.TableRow(children: [
                          pw.Text('Acct Manager: ', style: boldStyle),
                          pw.Text(s(data['amName'] ?? 'N/A'))
                        ]),
                      ],
                    ),
                  ]),
                ),
                pw.Expanded(
                  child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      mainAxisAlignment: pw.MainAxisAlignment.start,
                      children: [
                        pw.Text(
                            s(data['partner']?['name'] ??
                                'Change Networks LLC'),
                            style: boldStyle,
                            textAlign: pw.TextAlign.right),
                        pw.SizedBox(height: 6),
                        pw.Text(s(bank['beneficiaryAccountName'] ?? ''),
                            textAlign: pw.TextAlign.right),
                        pw.Text(s(bank['bankAddress'] ?? ''),
                            textAlign: pw.TextAlign.right),
                        pw.Text('Tel: ${s(bank['phone'] ?? '')}',
                            textAlign: pw.TextAlign.right),
                        pw.Text('Fax: ${s(bank['fax'] ?? '')}',
                            textAlign: pw.TextAlign.right),
                        pw.Text(s(bank['email'] ?? ''),
                            textAlign: pw.TextAlign.right),
                        pw.Text(
                            s(data['website'] ?? 'www.change-networks.com'),
                            textAlign: pw.TextAlign.right),
                      ]),
                ),
              ],
            ),
            pw.SizedBox(height: 20),
            pw.Table.fromTextArray(
              border: pw.TableBorder.all(),
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
              cellPadding: const pw.EdgeInsets.all(6),
              columnWidths: {
                0: const pw.IntrinsicColumnWidth(),
                1: const pw.IntrinsicColumnWidth(),
                2: const pw.FlexColumnWidth(),
                3: const pw.IntrinsicColumnWidth(),
                4: const pw.IntrinsicColumnWidth(),
              },
              headers: [
                '#',
                'Qty',
                'Product Code / Description',
                'Unit Price',
                'Amount'
              ],
              data: List<List<String>>.generate(products.length, (i) {
                final it = products[i] as Map<String, dynamic>;
                final pc = s(it['partCode'] ?? it['productCode']);
                final desc = s(it['description']);
                final qty = s(it['orderQty'] ?? it['qty']);
                final unit = n(it['unitPrice']);
                final line = n(it['linePrice'] ?? (unit * (num.tryParse(qty) ?? 0)));
                return [
                  '${i + 1}',
                  qty,
                  '$pc\n$desc',
                  money(currency, unit),
                  money(currency, line),
                ];
              }),
            ),
            pw.SizedBox(height: 10),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.SizedBox(
                width: 250,
                child: pw.Column(children: [
                  pw.Row(children: [
                    pw.Text('TOTAL IN $currency', style: boldStyle),
                    pw.Spacer(),
                    pw.Text(money(currency, grandTotal), style: greenStyle)
                  ]),
                ]),
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
                '${currency.toUpperCase()} ${InvoicePreviewDialog._amountInWords(grandTotal)}',
                style: greenStyle),
            pw.SizedBox(height: 16),
            pw.Divider(),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Center(child: pw.Text('CUSTOMER COLLECTION', style: boldStyle)),
                pw.SizedBox(height: 8),
                pw.Text(
                    'NOTES ON SALE: All documents necessary for import/customs clearance etc. should be asked in advance before shipment is released. No return or refund will be accepted for any reasons whatsoever due to lack/absent of any documents after the shipment.'),
                pw.SizedBox(height: 12),
                pw.Text(
                    'Goods remain the property of CHANGE Networks until paid for in full.'),
                pw.Text('Risk passes to buyer on delivery acceptance.'),
                pw.Text(
                    'Order subject to CHANGE Networks\' Terms and Conditions available on website www.change-networks.com'),
                pw.Text(
                    'All used equipment if supplied is without Software Licenses.'),
                pw.Text('Licensing is the responsibility of the end user.'),
                pw.Text(
                    'Order cancellation will be charged 25% as re-stocking fees.'),
              ],
            ),
            pw.Divider(height: 20),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                    'PLEASE SEND US WIRE TRANSFER COPY OR TT REFERENCE NO. TO ENABLE US TRACK PAYMENT.'),
                pw.SizedBox(height: 10),
                pw.Text('BANK DETAILS FOR REMITTANCE:', style: boldStyle),
                pw.SizedBox(height: 6),
                pw.Text(
                    'Beneficiary Account Name: ${s(bank['beneficiaryAccountName'])}'),
                pw.Text('IBAN Mandatory: ${s(bank['ibanMandatory'])}'),
                pw.Text('Swift Code: ${s(bank['swiftCode'])}'),
                pw.Text('Bank Name: ${s(bank['bankName'])}'),
                pw.Text('Bank Address: ${s(bank['bankAddress'])}'),
              ],
            ),
            pw.Spacer(),
            pw.Center(
                child: pw.Text(
                    'We appreciate and value your business.\nThank you for Choosing CHANGE Networks.')),
          ],
        );
      },
    ),
  );

  await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save());
}