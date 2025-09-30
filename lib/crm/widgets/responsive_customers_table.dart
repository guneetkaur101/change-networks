// lib/crm/widgets/responsive_customers_table.dart
import 'package:flutter/material.dart';
import '../crm_api.dart';

class ColMinWidths {
  final double idx, company, email, partner, am, date, status, locked, action;
  const ColMinWidths({
    required this.idx,
    required this.company,
    required this.email,
    required this.partner,
    required this.am,
    required this.date,
    required this.status,
    required this.locked,
    required this.action,
  });

  double minTotal(Map<String, bool> visible) {
    double w = 0;
    if (visible['checkbox'] == true) w += idx;
    if (visible['company'] == true) w += company;
    if (visible['email'] == true) w += email;
    if (visible['partnerType'] == true) w += partner;
    if (visible['am'] == true) w += am;
    if (visible['date'] == true) w += date;
    if (visible['status'] == true) w += status;
    if (visible['locked'] == true) w += locked;
    if (visible['action'] == true) w += action;
    return w;
  }
}

class ResponsiveCustomersTable extends StatefulWidget {
  final List<Customer> customers;
  final Map<String, bool> visible;
  final Set<int> selectedRows;
  final bool allSelected;
  final void Function(bool v) onToggleAll;
  final void Function(int index, bool selected) onToggleRow;
  final void Function(Customer c) onAction;
  final String Function(DateTime?) dateFmt;
  final String Function(Customer c) amDisplayFor;
  final ScrollController? verticalController;
  final ColMinWidths minWidths;
  final double rowHeight;
  final double headingHeight;

  const ResponsiveCustomersTable({
    super.key,
    required this.customers,
    required this.visible,
    required this.selectedRows,
    required this.allSelected,
    required this.onToggleAll,
    required this.onToggleRow,
    required this.onAction,
    required this.dateFmt,
    required this.verticalController,
    required this.minWidths,
    required this.rowHeight,
    required this.headingHeight,
    required this.amDisplayFor,
  });

  @override
  State<ResponsiveCustomersTable> createState() => _ResponsiveCustomersTableState();
}

class _ResponsiveCustomersTableState extends State<ResponsiveCustomersTable> {
  int? _hoverRow;
  String? _hoverCol;

  // Single shared horizontal controller for both header & body
  final ScrollController _hScroll = ScrollController();

  TextStyle get _headStyle => const TextStyle(fontWeight: FontWeight.w700, letterSpacing: .2);
  TextStyle get _cellStyle => const TextStyle(fontSize: 14);

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final min = widget.minWidths;
        final vis = widget.visible;

        final cols = <_ColSize>[];
        if (vis['checkbox'] == true) cols.add(_ColSize('idx', min.idx, flex: 1));
        if (vis['company'] == true) cols.add(_ColSize('company', min.company, flex: 3));
        if (vis['email'] == true) cols.add(_ColSize('email', min.email, flex: 3));
        if (vis['partnerType'] == true) cols.add(_ColSize('partner', min.partner, flex: 2));
        if (vis['am'] == true) cols.add(_ColSize('am', min.am, flex: 2));
        if (vis['date'] == true) cols.add(_ColSize('date', min.date, flex: 1));
        if (vis['status'] == true) cols.add(_ColSize('status', min.status, flex: 1));
        if (vis['locked'] == true) cols.add(_ColSize('locked', min.locked, flex: 1));
        if (vis['action'] == true) cols.add(_ColSize('action', min.action, flex: 1));

        final minTotal = min.minTotal(vis);
        final extra = (constraints.maxWidth - minTotal).clamp(0.0, double.infinity);
        final totalFlex = cols.fold<int>(0, (s, c) => s + c.flex);
        for (final c in cols) {
          final add = totalFlex > 0 ? extra * (c.flex / totalFlex) : 0.0;
          c.width = c.minWidth + add;
        }
        final totalWidth = cols.fold<double>(0, (s, c) => s + c.width);

        Widget cellBox({
          required String keyCol,
          required double width,
          required Widget child,
          int? rowIndex,
          bool header = false,
          bool isLast = false,
        }) {
          final isHover = rowIndex != null && _hoverRow == rowIndex && _hoverCol == keyCol;
          final bg = header
              ? const Color(0xFFF3F6FC)
              : (rowIndex != null && rowIndex.isEven ? const Color(0xFFF9FBFD) : Colors.white);
          return MouseRegion(
            onEnter: (_) => setState(() { _hoverRow = rowIndex; _hoverCol = keyCol; }),
            onExit: (_) => setState(() { _hoverRow = null; _hoverCol = null; }),
            child: Container(
              width: width,
              height: header ? widget.headingHeight : widget.rowHeight,
              padding: EdgeInsets.only(left: 10, right: isLast ? 0 : 10),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: isHover ? const Color(0xFFEFF6FF) : bg,
                border: Border(
                  right: BorderSide(color: isLast ? Colors.transparent : const Color(0xFFE5EAF3)),
                  bottom: BorderSide(color: header ? const Color(0xFFE5EAF3) : const Color(0xFFF1F3F7)),
                ),
              ),
              child: child,
            ),
          );
        }

        Tooltip tip(String text) => Tooltip(
          message: text,
          waitDuration: const Duration(milliseconds: 250),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: _cellStyle),
        );

        // Build header
        final header = Row(
          children: cols.map((c) {
            Widget child;
            switch (c.key) {
              case 'idx':
                child = Row(
                  children: [
                    const SizedBox(width: 28),
                    Tooltip(
                      message: 'Select all (visible rows)',
                      child: Checkbox(
                        value: widget.allSelected && widget.customers.isNotEmpty,
                        onChanged: (v) => widget.onToggleAll(v ?? false),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                );
                break;
              case 'company': child = Text('COMPANY NAME', style: _headStyle); break;
              case 'email': child = Text('EMAIL', style: _headStyle); break;
              case 'partner': child = Text('PARTNER TYPE', style: _headStyle); break;
              case 'am': child = Text('AM', style: _headStyle); break;
              case 'date': child = Text('DATE', style: _headStyle); break;
              case 'status': child = Text('STATUS', style: _headStyle); break;
              case 'locked': child = Text('LOCKED', style: _headStyle); break;
              case 'action': child = Text('ACTION', style: _headStyle); break;
              default: child = const SizedBox();
            }
            return cellBox(
              keyCol: c.key,
              width: c.width,
              child: child,
              header: true,
              isLast: c.key == cols.last.key,
            );
          }).toList(),
        );

        return Padding(
          padding: const EdgeInsets.all(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE5EAF3)),
              boxShadow: const [BoxShadow(blurRadius: 6, spreadRadius: 0, color: Color(0x11000000), offset: Offset(0, 2))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Column(
                children: [
                  // Header
                  SizedBox(
                    width: double.infinity,
                    child: ScrollConfiguration(
                      behavior: const _NoGlow(),
                      child: SingleChildScrollView(
                        controller: _hScroll,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(width: totalWidth, child: header),
                      ),
                    ),
                  ),
                  const Divider(height: 1, color: Color(0xFFE5EAF3)),
                  // Body
                  Expanded(
                    child: Scrollbar(
                      controller: widget.verticalController,
                      child: ScrollConfiguration(
                        behavior: const _NoGlow(),
                        child: SingleChildScrollView(
                          controller: _hScroll, // <-- shared with header to keep perfect sync
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: totalWidth,
                            child: ListView.builder(
                              controller: widget.verticalController,
                              itemExtent: widget.rowHeight,
                              itemCount: widget.customers.length,
                              itemBuilder: (ctx, i) {
                                final cst = widget.customers[i];
                                final isLocked = cst.status.trim() == 'Locked';
                                return Row(
                                  children: cols.map((c) {
                                    Widget child;
                                    switch (c.key) {
                                      case 'idx':
                                        child = Row(
                                          children: [
                                            SizedBox(
                                              width: 28,
                                              child: Text('${i + 1}', textAlign: TextAlign.center, style: _cellStyle),
                                            ),
                                            Checkbox(
                                              value: widget.selectedRows.contains(i),
                                              onChanged: (v) => widget.onToggleRow(i, v == true),
                                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            ),
                                          ],
                                        );
                                        break;
                                      case 'company':
                                        child = tip(cst.companyName.isEmpty ? '-' : cst.companyName);
                                        break;
                                      case 'email':
                                        child = tip(cst.email);
                                        break;
                                      case 'partner':
                                        child = tip(cst.partnerType);
                                        break;
                                      case 'am':
                                        child = tip(widget.amDisplayFor(cst));
                                        break;
                                      case 'date':
                                        child = tip(widget.dateFmt(cst.createdAt));
                                        break;
                                      case 'status':
                                        child = Row(
                                          children: [
                                            Tooltip(
                                              message: isLocked ? 'Locked' : 'Unlocked',
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: isLocked ? const Color(0xFFE9F6EA) : const Color(0xFFFDF3E6),
                                                  borderRadius: BorderRadius.circular(999),
                                                  border: Border.all(
                                                    color: isLocked ? const Color(0xFF52B35A) : const Color(0xFFE2AA57),
                                                  ),
                                                ),
                                                child: Text(
                                                  isLocked ? 'Locked' : 'Unlocked',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    color: isLocked ? const Color(0xFF2E7D32) : const Color(0xFF8A611E),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        );
                                        break;
                                      case 'locked':
                                        child = tip(widget.dateFmt(cst.lockedAt));
                                        break;
                                      case 'action':
                                        child = Align(
                                          alignment: Alignment.centerLeft,
                                          child: Tooltip(
                                            message: 'Edit / Lock / Unlock',
                                            child: IconButton(
                                              padding: EdgeInsets.zero,
                                              icon: const Icon(Icons.edit, size: 18),
                                              onPressed: () => widget.onAction(cst),
                                            ),
                                          ),
                                        );
                                        break;
                                      default:
                                        child = const SizedBox();
                                    }
                                    return cellBox(
                                      keyCol: c.key,
                                      width: c.width,
                                      child: child,
                                      rowIndex: i,
                                      isLast: c.key == cols.last.key,
                                    );
                                  }).toList(),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ColSize {
  final String key;
  final double minWidth;
  final int flex;
  double width;
  _ColSize(this.key, this.minWidth, {this.flex = 1}) : width = minWidth;
}

class _NoGlow extends ScrollBehavior {
  const _NoGlow();
  @override
  Widget buildViewportChrome(BuildContext context, Widget child, AxisDirection axisDirection) => child;
}
