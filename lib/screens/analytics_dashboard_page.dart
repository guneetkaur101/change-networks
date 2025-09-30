
// FILE: lib/screens/analytics_dashboard_page.dart
// =============================================================

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'dart:ui' as ui show TextDirection, lerpDouble, FontFeature, ImageByteFormat, Image;
import '../services/analytics_api.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';


// ======================== Small helpers ========================

String _money(num v) {
  final f =
  NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 0);
  return f.format(v);
}

String _pct(num v) => '${v.toStringAsFixed(2)}%';

String _monthName(int m) => DateFormat.MMM().format(DateTime(2000, m));
// Clamp aggressive OS text scaling (e.g., Windows 125–150%)
Widget _withClampedTextScale(BuildContext context, Widget child) {
  final mq = MediaQuery.of(context);
  final clamped = mq.textScaler.clamp(maxScaleFactor: 1.15);
  return MediaQuery(data: mq.copyWith(textScaler: clamped), child: child);
}

// Horizontally scrollable wrapper for any DataTable (or wide child)
class _TableWrap extends StatefulWidget {
  const _TableWrap({required this.child});
  final Widget child;

  @override
  State<_TableWrap> createState() => _TableWrapState();
}
// Snap a logical width to the device pixel grid, but never exceed it.
double _snapLE(BuildContext context, double width) {
  final dpr = MediaQuery.of(context).devicePixelRatio;
  return (width * dpr).floorToDouble() / dpr;
}

class _TableWrapState extends State<_TableWrap> {
  final _ctrl = ScrollController();
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      return Scrollbar(
        controller: _ctrl,
        thumbVisibility: true,
        notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
        child: SingleChildScrollView(
          controller: _ctrl,
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(
// snap to <= available width to avoid sub-pixel overflow
              minWidth: _snapLE(context, c.maxWidth),
            ),
            child: widget.child,
          ),

        ),
      );
    });
  }
}

enum _NumKind { int_, money, percent }

class _AnimatedNumber extends StatefulWidget {
  const _AnimatedNumber({
    super.key,
    required this.value,
    required this.kind,
    this.from,
    this.decimals = 2,
    this.duration = const Duration(milliseconds: 420),
    this.curve = Curves.easeInOutCubic,
    this.textStyle,
  });

  final double value;
  final double? from;         // if null, animates from current to value on first build
  final _NumKind kind;
  final int decimals;         // for percent
  final Duration duration;
  final Curve curve;
  final TextStyle? textStyle;

  @override
  State<_AnimatedNumber> createState() => _AnimatedNumberState();
}

class _AnimatedNumberState extends State<_AnimatedNumber>
    with SingleTickerProviderStateMixin {
  late AnimationController _c;
  late Animation<double> _a;
  double _start = 0, _end = 0;

  @override
  void initState() {
    super.initState();
    _start = widget.from ?? widget.value;
    _end = widget.value;
    _c = AnimationController(vsync: this, duration: widget.duration);
    _a = CurvedAnimation(parent: _c, curve: widget.curve);
    if ((_end - _start).abs() < 1e-9) {
      _c.value = 1.0;
    } else {
      _c.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedNumber old) {
    super.didUpdateWidget(old);
    final newStart = widget.from ?? _end;
    final newEnd = widget.value;
    if ((newEnd - _end).abs() > 1e-9 || (newStart - _start).abs() > 1e-9) {
      _start = newStart;
      _end = newEnd;
      _c.duration = widget.duration;
      _c
        ..value = 0
        ..forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String _format(double v) {
    switch (widget.kind) {
      case _NumKind.int_:
        return v.round().toString();
      case _NumKind.money:
        return _money(v);
      case _NumKind.percent:
        return '${v.toStringAsFixed(widget.decimals)}%';
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.textStyle ??
        GoogleFonts.inter(fontWeight: FontWeight.w600);
    return AnimatedBuilder(
      animation: _a,
      builder: (_, __) {
        final t = _a.value;
        final v = _start + ( _end - _start ) * t;
        return Align(
          alignment: Alignment.centerRight,
          child: Text(_format(v), style: style),
        );
      },
    );
  }
}
// ─── Hoverable row card (light shadow, deeper on hover) ───────────────────────
class _HoverRowCard extends StatefulWidget {
  const _HoverRowCard({super.key, required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10)});
  final Widget child;
  final EdgeInsets padding;

  @override
  State<_HoverRowCard> createState() => _HoverRowCardState();
}

class _HoverRowCardState extends State<_HoverRowCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit:  (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOut,
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: widget.padding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(_hover ? 0.10 : 0.05),
              blurRadius: _hover ? 12 : 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: widget.child,
      ),
    );
  }
}

// Compact header strip used above the list
class _ListHeader extends StatelessWidget {
  const _ListHeader({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(children: children),
    );
  }
}

Widget _hdr(String t, {TextAlign align = TextAlign.left}) => Text(
  t,
  textAlign: align,
  style: GoogleFonts.inter(fontWeight: FontWeight.w700, color: Colors.grey[700]),
);
Widget _numRight(String t) => Align(
  alignment: Alignment.centerRight,
  child: Text(
    t,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: GoogleFonts.inter(
      fontWeight: FontWeight.w700,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
      color: t.trimLeft().startsWith('\$') ? const Color(0xFF16A34A) : null, // green for $
    ),
  ),
);

Widget _numCellTight(String text) => Align(
  alignment: Alignment.centerRight,
  child: Text(
    text,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: GoogleFonts.inter(
      fontWeight: FontWeight.w700,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
      color: text.trimLeft().startsWith('\$') ? const Color(0xFF16A34A) : null, // green for $
    ),
  ),
);


class _EqualWidthRow extends StatelessWidget {
  const _EqualWidthRow({super.key, required this.children, this.spacing = 12});
  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, c) {
      final n = children.length;
      final gaps = spacing * (n - 1);
      final avail = (c.maxWidth - gaps).clamp(0.0, double.infinity);
      final base = (avail / n).floorToDouble();
      final last = avail - base * (n - 1); // remainder -> last; sum == avail
      return Row(
        children: [
          for (int i = 0; i < n; i++) ...[
            SizedBox(width: i == n - 1 ? last : base, child: children[i]),
            if (i != n - 1) SizedBox(width: spacing),
          ]
        ],
      );
    });
  }
}

// Small rank badge used in the first column
class _RankBadge extends StatelessWidget {
  const _RankBadge(this.index, {this.color = const Color(0xFF111827)});
  final int index;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22, height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.grey.shade100,
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Text(
        '$index',
        style: GoogleFonts.inter(
          fontWeight: FontWeight.w800,
          fontSize: 11.5,
          color: color,
        ),
      ),
    );
  }
}
String _amLabelForUi(String raw) {
  final s = raw.trim();
  final looksShortId = RegExp(  r'^[0-9a-f]{2,}(?:\.\.\.|…)[0-9a-f]{2,}$', caseSensitive: false).hasMatch(s);
  final looksObjectId = RegExp(r'^[0-9a-f]{24}$', caseSensitive: false).hasMatch(s);
  return (looksShortId || looksObjectId || s.isEmpty) ? 'test' : s;
}


MaterialStateProperty<Color?> zebraRowColor(int index) {
  const even = Color(0xFFFAFAFB); // very light gray
  const odd  = Colors.white;
  const hover= Color(0xFFF1F5F9);
  return MaterialStateProperty.resolveWith((states) {
    if (states.contains(MaterialState.hovered)) return hover;
    return (index.isOdd) ? even : odd; // 1-based: 1,3,5... get 'even' shade
  });
}

final _headerBg = MaterialStateProperty.all(const Color(0xFFF8FAFC));


// ----- Nice axis helper for clean 0..N scales (N=1,2,2.5,5,10 × 10^k) -----
class _NiceAxis {
  final double max;
  final double step;
  final int count; // number of steps (so ticks are 0..count)
  const _NiceAxis(this.max, this.step, this.count);
}

_NiceAxis _niceAxis(double dataMax, {int targetTicks = 4}) {
  if (dataMax <= 0) return const _NiceAxis(1, 0.25, 4);
  double p10(num x) => math.pow(10, x).toDouble();

  int exp = (math.log(dataMax) / math.ln10).floor();
  double f = dataMax / p10(exp);
  double niceF = (f <= 1)
      ? 1
      : (f <= 2)
      ? 2
      : (f <= 2.5)
      ? 2.5
      : (f <= 5)
      ? 5
      : 10;
  final niceMax = niceF * p10(exp);

  final rawStep = niceMax / targetTicks;
  final stepExp = (math.log(rawStep) / math.ln10).floor();
  final stepF = rawStep / p10(stepExp);
  final niceStepF = (stepF <= 1)
      ? 1
      : (stepF <= 2)
      ? 2
      : (stepF <= 2.5)
      ? 2.5
      : (stepF <= 5)
      ? 5
      : 10;
  final niceStep = niceStepF * p10(stepExp);

  final cnt = (niceMax / niceStep).round(); // usually 4 or 5
  return _NiceAxis(niceMax, niceStep, cnt);
}

// Tooltip bubble that stays inside the chart/card bounds
class _SmartBubble extends StatelessWidget {
  const _SmartBubble({
    required this.anchor, // where the arrow points
    required this.containerWidth, // width of the Stack/card
    required this.title,
    required this.subtitle,
    this.maxWidth = 260,
    this.subtitleColor, // NEW
  });

  final Offset anchor;
  final double containerWidth;
  final String title;
  final String subtitle;
  final double maxWidth;
  final Color? subtitleColor; // NEW

  @override
  Widget build(BuildContext context) {
    final w = math.min(maxWidth, containerWidth * 0.8);

// prefer right side; flip left if it would overflow
    double left = anchor.dx + 10;
    if (left + w > containerWidth - 8) left = anchor.dx - w - 10;
    left = left.clamp(0.0, math.max(0.0, containerWidth - w));

    double top = anchor.dy - 40;
    if (top < 0) top = 0;

    return Positioned(
      left: left,
      top: top,
      child: Material(
        elevation: 2,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: w,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF2563EB),
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

double _safePct((double, double) t) {
  final sales = t.$1, target = t.$2;
  if (target <= 0) return sales > 0 ? 200.0 : 0.0;
  return (sales / target) * 100.0;
}



// ===== Compact ranked table (width-aware, card rows, no overflow) =====

class _CompactRankedTable<T> extends StatelessWidget {
  const _CompactRankedTable({
    super.key,
    required this.rows,
    required this.labelTitle,
    required this.label,
    required this.qty,
    required this.amount,
    required this.qtyPct,
    required this.amountPct,
  });

  final List<T> rows;
  final String labelTitle;
  final String Function(T) label;
  final num Function(T) qty;
  final num Function(T) amount;
  final double Function(T) qtyPct;
  final double Function(T) amountPct;

  @override
  Widget build(BuildContext context) {
    const double rankW = 36;

    return LayoutBuilder(builder: (context, c) {
// Switch point: below this width we go compact
      final bool isNarrow = c.maxWidth < 620;

// (label, qty, amount, qty%, amt%)
      const wideFlex    = (7, 3, 4, 3, 3);
      const narrowFlex  = (6, 3, 4, 0, 0); // hide % columns on the main row
      final f = isNarrow ? narrowFlex : wideFlex;

      Widget header() => _ListHeader(children: [
        SizedBox(width: rankW, child: _hdr('#', align: TextAlign.center)),
        Expanded(flex: f.$1, child: _hdr(labelTitle)),
        Expanded(flex: f.$2, child: _hdr('QTY', align: TextAlign.right)),
        Expanded(flex: f.$3, child: _hdr('AMOUNT', align: TextAlign.right)),
        if (f.$4 > 0) Expanded(flex: f.$4, child: _hdr('QTY %', align: TextAlign.right)),
        if (f.$5 > 0) Expanded(flex: f.$5, child: _hdr('AMOUNT %', align: TextAlign.right)),
      ]);

      Widget row(int i, T r) => _HoverRowCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              SizedBox(width: rankW, child: Center(child: _RankBadge(i + 1))),
              Expanded(
                flex: f.$1,
                child: Tooltip(
                  message: label(r),
                  waitDuration: const Duration(milliseconds: 350),
                  child: Text(
                    label(r),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              Expanded(flex: f.$2, child: _numCellTight('${qty(r)}')),
              Expanded(flex: f.$3, child: _numCellTight(_money(amount(r)))),
              if (f.$4 > 0) Expanded(flex: f.$4, child: _numCellTight(_pct(qtyPct(r)))),
              if (f.$5 > 0) Expanded(flex: f.$5, child: _numCellTight(_pct(amountPct(r)))),
            ]),

// Compact extras: percent chips drop under the main row
            if (isNarrow)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: rankW + 2),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    _StatChip('Qty %', _pct(qtyPct(r))),
                    _StatChip('Amt %', _pct(amountPct(r))),
                  ],
                ),
              ),
          ],
        ),
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header(),
          const SizedBox(height: 8),
          for (int i = 0; i < rows.length; i++) row(i, rows[i]),
        ],
      );
    });
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label: $value',
        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}

// Right-align helper for numeric cells
Widget _numCell(String text) =>
    Align(alignment: Alignment.centerRight, child: Text(text));

enum DurationFilter { ytd, m1, m3, m6, q1, q2, q3, q4, y1, y3, y5 }

extension DurationFilterX on DurationFilter {
  String get label => switch (this) {
    DurationFilter.ytd => 'YTD',
    DurationFilter.m1 => '1M',
    DurationFilter.m3 => '3M',
    DurationFilter.m6 => '6M',
    DurationFilter.q1 => 'Q1',
    DurationFilter.q2 => 'Q2',
    DurationFilter.q3 => 'Q3',
    DurationFilter.q4 => 'Q4',
    DurationFilter.y1 => '1Y',
    DurationFilter.y3 => '3Y',
    DurationFilter.y5 => '5Y',
  };

  /// EXACT codes your backend expects (e.g.
  ///
  /// /dashboard/getcategory?duration=1Y)
  String get apiParam => switch (this) {
    DurationFilter.ytd => 'YTD',
    DurationFilter.m1 => '1M',
    DurationFilter.m3 => '3M',
    DurationFilter.m6 => '6M',
    DurationFilter.q1 => 'Q1',
    DurationFilter.q2 => 'Q2',
    DurationFilter.q3 => 'Q3',
    DurationFilter.q4 => 'Q4',
    DurationFilter.y1 => '1Y',
    DurationFilter.y3 => '3Y',
    DurationFilter.y5 => '5Y',
  };
}

enum Metric { valueUSD, amountPct, qtyPct, qty }

extension MetricLabel on Metric {
  String get label => switch (this) {
    Metric.valueUSD => 'Value (\$)',
    Metric.amountPct => 'Amount (%)',
    Metric.qtyPct => 'Qty (%)',
    Metric.qty => 'QTY',
  };
}

// ---------------- Shared range/calendar ----------------

enum QuickRange { ytd, m3, m6, y1, y3 }

extension QuickRangeX on QuickRange {
  String get label => switch (this) {
    QuickRange.ytd => 'YTD',
    QuickRange.m3 => '3M',
    QuickRange.m6 => '6M',
    QuickRange.y1 => '1Y',
    QuickRange.y3 => '3Y',
  };
  String get api => switch (this) {
    QuickRange.ytd => 'YTD',
    QuickRange.m3 => '3M',
    QuickRange.m6 => '6M',
    QuickRange.y1 => '1Y',
    QuickRange.y3 => '3Y',
  };
}

class DashboardRange extends ChangeNotifier {
  DashboardRange({required this.year, this.range = QuickRange.ytd});
  int year;
  QuickRange range;

  void setYear(int y) {
    if (y == year) return;
    year = y;
    notifyListeners();
  }

  void setRange(QuickRange r) {
    if (r == range) return;
    range = r;
    notifyListeners();
  }
}

// ---------------- Shell & Header bits ----------------

class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.title,
    required this.child,
    required this.trailing,
  });

  final String title;
  final Widget child;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
// fixed height header so both cards line up
// NOTE: +1px right padding avoids sub-pixel flex overflow warnings.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 9, 8), // ← was (12,8,8,8)
            child: SizedBox(
              height: 40,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
// Always “loose” sizing + horizontal scroll so it can never overflow.
                  Flexible(
                    fit: FlexFit.loose,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        height: 32,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true, // keep right edge pinned
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [trailing],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, thickness: .6, color: Color(0x14000000)),
// Small right padding here too keeps inner Rows ultra-safe.
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 9, 8),
            child: child,
          ),
        ],
      ),
    );
  }
}



class _ToggleIcons extends StatelessWidget {
  const _ToggleIcons({
    required this.isChart,
    required this.onGrid,
    required this.onChart,
  });

  final bool isChart;
  final VoidCallback onGrid, onChart;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    BoxDecoration deco(bool active) => BoxDecoration(
      color: active ? c.withOpacity(.08) : Colors.white,
      border: Border.all(color: active ? c : Colors.grey.shade300),
      borderRadius: BorderRadius.circular(7),
    );

    return Row(children: [
      Tooltip(
        message: 'Table',
        child: InkWell(
          onTap: onGrid,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            decoration: deco(!isChart),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Icon(Icons.grid_on_rounded, size: 14, color: !isChart ? c : const Color(0xFF111827)),
          ),
        ),
      ),
      const SizedBox(width: 4),
      Tooltip(
        message: 'Graph',
        child: InkWell(
          onTap: onChart,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            decoration: deco(isChart),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Icon(Icons.bar_chart_rounded, size: 14, color: isChart ? c : const Color(0xFF111827)),
          ),
        ),
      ),
    ]);
  }
}


// 3-way view for table / Amount% chart / Qty% chart
enum _TriView { table, amountPct, qtyPct }

class _TriToggleIcons extends StatelessWidget {
  const _TriToggleIcons({required this.view, required this.onChanged});
  final _TriView view;
  final ValueChanged<_TriView> onChanged;

  @override
  Widget build(BuildContext context) {
    final inactive = Colors.grey.shade600;
    final active = const Color(0xFF111827);

    Widget btn(IconData icon, bool isActive, VoidCallback onTap, String tip) {
      return Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: isActive ? active : inactive),
          ),
        ),
      );
    }

    return Row(
      children: [
        btn(Icons.grid_on_rounded,          view == _TriView.table,     () => onChanged(_TriView.table),     'Table'),
        const SizedBox(width: 6),
        btn(Icons.bar_chart_rounded,        view == _TriView.amountPct, () => onChanged(_TriView.amountPct), 'Amount %'),
        const SizedBox(width: 6),
        btn(Icons.stacked_bar_chart_rounded,view == _TriView.qtyPct,    () => onChanged(_TriView.qtyPct),    'Qty %'),
      ],
    );
  }
}

class _YearDropdown extends StatelessWidget {
  const _YearDropdown({required this.year, required this.onChanged});
  final int year;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final years = List<int>.generate(12, (i) => 2017 + i); // 2017..2028

    return PopupMenuButton<int>(
      onSelected: onChanged,
      tooltip: 'Select year',
      itemBuilder: (context) => [
        for (final y in years.reversed)
          PopupMenuItem<int>(
            value: y,
            child:
            Text('$y', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
          ),
      ],
      offset: const Offset(0, 36),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Text('$year',
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700, letterSpacing: 0.2)),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }
}
class _RangeSegmented extends StatelessWidget {
  const _RangeSegmented({required this.active, required this.onChanged});
  final QuickRange active;
  final ValueChanged<QuickRange> onChanged;

  @override
  Widget build(BuildContext context) {
    final pills = QuickRange.values;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final p in pills)
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () => onChanged(p),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: p == active ? const Color(0xFF10B981) : Colors.white,
                border: Border.all(
                  color: p == active ? const Color(0xFF10B981) : Colors.grey.shade300,
                ),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                p.label,
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                  color: p == active ? Colors.white : Colors.black87,
                ),
              ),
            ),
          ),
      ],
    );
  }
}


class _RangePillsColorful extends StatelessWidget {
  const _RangePillsColorful({
    required this.active,
    required this.onChanged,
  });

  final DurationFilter active;
  final ValueChanged<DurationFilter> onChanged;

  Color _activeColor(DurationFilter d) => switch (d) {
    DurationFilter.ytd => const Color(0xFF2563EB), // blue
    DurationFilter.m1  => const Color(0xFF22C55E), // green
    DurationFilter.m3  => const Color(0xFFF59E0B), // amber
    DurationFilter.m6  => const Color(0xFF6366F1), // indigo
    DurationFilter.q1  => const Color(0xFF60A5FA), // sky
    DurationFilter.q2  => const Color(0xFF14B8A6), // teal
    DurationFilter.q3  => const Color(0xFFEAB308), // yellow
    DurationFilter.q4  => const Color(0xFFF43F5E), // rose
    DurationFilter.y1  => const Color(0xFF8B5CF6), // violet
    DurationFilter.y3  => const Color(0xFF0EA5E9), // light blue
    DurationFilter.y5  => const Color(0xFF374151), // slate
  };

  @override
  Widget build(BuildContext context) {
    final items = DurationFilter.values;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final d in items)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => onChanged(d),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: d == active ? _activeColor(d) : Colors.white,
                border: Border.all(
                  color: d == active ? _activeColor(d) : Colors.grey.shade300,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                d.label,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: d == active ? Colors.white : Colors.black87,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ───────────────── Unified range bar (From/To + quick pills) ─────────────────
class _UnifiedRangeBar extends StatelessWidget {
  const _UnifiedRangeBar({
    required this.duration,
    required this.onDuration,
    required this.from,
    required this.to,
    required this.onSubmitDates,
  });

  final DurationFilter duration;
  final ValueChanged<DurationFilter> onDuration;
  final DateTime? from, to;
  /// Called whenever user picks/clears a date or taps "Submit".
  final void Function(DateTime? from, DateTime? to) onSubmitDates;

  static final DateTime _minDate = DateTime(1990, 1, 1);
  static final DateTime _maxDate = DateTime(2100, 12, 31);

  Future<void> _pick(BuildContext ctx, {required bool isFrom}) async {
    final now = DateTime.now();

// Start from existing value (if any), otherwise today — then clamp to range.
    DateTime initial = (isFrom ? from : to) ?? now;
    if (initial.isBefore(_minDate)) initial = _minDate;
    if (initial.isAfter(_maxDate)) initial = _maxDate;

    final picked = await showDatePicker(
      context: ctx,
      initialDate: initial,
      firstDate: _minDate,
      lastDate: _maxDate,
      helpText: isFrom ? 'Select from date' : 'Select to date',
      cancelText: 'Cancel',
      confirmText: 'OK',
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );

    if (picked != null) {
      onSubmitDates(isFrom ? picked : from, isFrom ? to : picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    String fmt(DateTime? d) =>
        d == null ? 'dd-mm-yyyy' : DateFormat('dd-MM-yyyy').format(d);
    return SizedBox(                          // ← wrap Card
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: Colors.grey.shade100,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              Text('From date',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
              _DateBox(
                width: 170,
                text: fmt(from),
                onTap: () => _pick(context, isFrom: true),
                onClear: from == null
                    ? null
                    : () => onSubmitDates(null, to), // clear only "from"
              ),
              Text('To date',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
              _DateBox(
                width: 170,
                text: fmt(to),
                onTap: () => _pick(context, isFrom: false),
                onClear:
                to == null ? null : () => onSubmitDates(from, null), // clear only "to"
              ),

              ElevatedButton(
                onPressed: () => onSubmitDates(from, to),
                child: const Text('Submit'),
              ),

// Clear both with one click
              TextButton.icon(
                onPressed: (from == null && to == null)
                    ? null
                    : () => onSubmitDates(null, null),
                icon: const Icon(Icons.clear),
                label: const Text('Clear dates'),
              ),

// Quick pills
              _RangePillsColorful(active: duration, onChanged: onDuration),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact input that looks like a TextField and supports clear + calendar icons.
class _DateBox extends StatelessWidget {
  const _DateBox({
    required this.text,
    required this.onTap,
    this.onClear,
    this.width = 160,
  });

  final String text;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final double width;

  @override
  Widget build(BuildContext context) {
    final controller = TextEditingController(text: text);

    return SizedBox(
      width: width,
      child: TextField(
        controller: controller,
        readOnly: true,
        onTap: onTap,
        decoration: InputDecoration(
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding:
          const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
// show calendar always; show clear when there is a date value
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onClear != null && text != 'dd-mm-yyyy')
                IconButton(
                  tooltip: 'Clear date',
                  onPressed: onClear,
                  icon: const Icon(Icons.close, size: 18),
                ),
              IconButton(
                tooltip: 'Pick date',
                onPressed: onTap,
                icon: const Icon(Icons.calendar_today, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}



/// (Optional) AM display names until the API returns them directly.
const Map<String, String> _amName = {
  '67dd61120b899e9682d38a35': 'Rupali More',
  '67dd61160b899e9682d38a3b': 'Saddam Khan',
  '67dd61150b899e9682d38a39': 'Karishma Sahni',
  '67dd611a0b899e9682d38a45': 'Zaid Khan',
};

const Map<String, String> _amAvatar = {
  // Rupali More
  '67dd61120b899e9682d38a35': 'asset:assets/avatars/am_image_1.png',

  // Karishma Sahni
  '67dd61150b899e9682d38a39': 'asset:assets/avatars/am_image_1.png',

  // Saddam Khan
  '67dd61160b899e9682d38a3b': 'asset:assets/avatars/am_image_2.png',

  // Zaid Khan
  '67dd611a0b899e9682d38a45': 'asset:assets/avatars/am_image_2.png',
};

const _amNames = <String, String>{
  '67dd61120b899e9682d38a35': 'Rupali More',
  '67dd61320b899e9682d38a6f': 'Vinutha Shetty',
  '67dd611c0b899e9682d38a49': 'Zuber Farooqui',
  '67dd61100b899e9682d38a31': 'Karishma Sahni',
  '67dd61150b899e9682d38a39': 'Zaid Khan',
  '67dd61090b899e9682d38a2c': 'Upasna Singh',
  '64f105263f9bc5caa9d4eac0': 'Azlan Siddiqui',
};

// Small avatar with green "active" dot
class _AvatarWithStatus extends StatelessWidget {
  const _AvatarWithStatus({required this.name, required this.url, this.active = true});
  final String name;
  final String? url;
  final bool active;

  ImageProvider? _providerFrom(String? u) {
    if (u == null || u.isEmpty) return null;
    // If the string starts with 'asset:', load from bundled assets; otherwise treat as URL
    if (u.startsWith('asset:')) return AssetImage(u.substring(6));
    return NetworkImage(u);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: Colors.grey.shade200,
          backgroundImage: _providerFrom(url),   // <-- changed line
          child: (url == null || url!.isEmpty)
              ? Text(_initials(name), style: const TextStyle(fontWeight: FontWeight.bold))
              : null,
        ),
        // (rest unchanged) …

        if (active)
          Positioned(
            bottom: -1,
            left: -1,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: const Color(0xFF10B981),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
      ],
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 'AM';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
}

// ---------------- Page section ----------------


class TopSalesCluster extends StatefulWidget {
  const TopSalesCluster({super.key, required this.api});
  final AnalyticsApi api;

  @override
  State<TopSalesCluster> createState() => _TopSalesClusterState();
}

class _TopSalesClusterState extends State<TopSalesCluster>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  DurationFilter _dur = DurationFilter.ytd;
  DateTime? _from, _to;

// caches + loading flags
  List<TopCategoryRanked> _catsCache = const [];
  bool _catsLoading = false;

  List<TopCountryRanked> _countriesCache = const [];
  bool _countriesLoading = false;

  List<TopProductRanked> _productsCache = const [];
  bool _productsLoading = false;

// views/toggles
  _TriView _catView = _TriView.amountPct;
  _TriView _countryView = _TriView.amountPct;
  _TriView _productView = _TriView.amountPct;

  late Future<List<TopCategoryRanked>> _fCats;
  late Future<List<TopCountryRanked>> _fCountries;
  late Future<List<TopProductRanked>> _fProducts;

  @override
  void initState() {
    super.initState();
    _reloadAll();
  }

  void _reloadAll() {
    setState(() {
      _catsLoading = true;
      _countriesLoading = true;
      _productsLoading = true;

      _fCats = widget.api
          .buildTopCategories(_dur.apiParam, year: null, limit: 12)
          .then((v) {
        setState(() {
          _catsCache = v;
          _catsLoading = false;
        });
        return v;
      });

      _fCountries = widget.api
          .buildTopCountries(_dur.apiParam, year: null, limit: 12)
          .then((v) {
        setState(() {
          _countriesCache = v;
          _countriesLoading = false;
        });
        return v;
      });

      _fProducts = widget.api
          .buildTopProducts(_dur.apiParam, year: null, limit: 12)
          .then((v) {
        setState(() {
          _productsCache = v;
          _productsLoading = false;
        });
        return v;
      });
    });
  }

  void _onDuration(DurationFilter d) {
    _dur = d;
    _from = null;
    _to = null;
    _reloadAll();
  }

  void _onSubmitDates(DateTime? f, DateTime? t) {
    _from = f;
    _to = t;
    _reloadAll();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
// one shared range bar
        _UnifiedRangeBar(
          duration: _dur,
          onDuration: _onDuration,
          from: _from,
          to: _to,
          onSubmitDates: _onSubmitDates,
        ),
        const SizedBox(height: 12),

// ── Row 1: PIE (left) + tri-toggle details (right) ───────────────
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
// LEFT: PIE
            Expanded(
              child: _CardShell(
                title: 'Top Selling Category',
                trailing: const SizedBox.shrink(),
                child: FutureBuilder<List<TopCategoryRanked>>(
                  future: _fCats,
                  builder: (context, snap) {
                    final waiting = snap.connectionState == ConnectionState.waiting;

                    if (waiting && _catsCache.isEmpty) {
                      return const SizedBox(height: 360, child: _FancyDonutLoader());
                    }
                    if (snap.hasError && _catsCache.isEmpty) {
                      return _Error(message: '${snap.error}', onRetry: _reloadAll);
                    }

                    final rows = snap.data ?? _catsCache;

                    return Stack(
                      children: [
                        _TopCategoriesPie(rows: rows, height: 360),
                        if (_catsLoading && _catsCache.isNotEmpty)
                          const Positioned.fill(child: _GlassUpdateShimmer()),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 12),
// RIGHT: details (table / Amount% / Qty%)
            Expanded(
              child: _CardShell(
                title: 'Top Category — Details',
                trailing: _TriToggleIcons(
                  view: _catView,
                  onChanged: (v) => setState(() => _catView = v),
                ),
                child: FutureBuilder<List<TopCategoryRanked>>(
                  future: _fCats,
                  builder: (context, snap) {
                    final waiting = snap.connectionState == ConnectionState.waiting;

                    if (waiting && _catsCache.isEmpty) {
                      return const SizedBox(height: 360, child: _FancyDonutLoader());
                    }
                    if (snap.hasError && _catsCache.isEmpty) {
                      return _Error(message: '${snap.error}', onRetry: _reloadAll);
                    }

                    final rows = snap.data ?? _catsCache;

                    Widget content;
                    switch (_catView) {
                      case _TriView.table:
                        content = _GenericRankedTable<TopCategoryRanked>(
                          rows: rows,
                          labelTitle: 'CATEGORY',
                          label: (r) => r.categoryName,
                          qty: (r) => r.totalQty,
                          amount: (r) => r.totalFinalPrice,
                          qtyPct: (r) => r.qtyPercentage,
                          amountPct: (r) => r.valuePercentage,
                        );
                        break;
                      case _TriView.amountPct:
                        content = _GenericHBarChart<TopCategoryRanked>(
                          items: rows,
                          label: (r) => r.categoryName,
                          valuePct: (r) => r.valuePercentage,
                          subtitleFor: (r) => 'Amount % : ${r.valuePercentage.toStringAsFixed(2)}',
                          variantKey: 'amount',
                        );
                        break;
                      case _TriView.qtyPct:
                        content = _GenericHBarChart<TopCategoryRanked>(
                          items: rows,
                          label: (r) => r.categoryName,
                          valuePct: (r) => r.qtyPercentage,
                          subtitleFor: (r) => 'Qty % : ${r.qtyPercentage.toStringAsFixed(2)}',
                          variantKey: 'qty',
                        );
                        break;
                    }

                    return Stack(
                      children: [
                        content,
                        if (_catsLoading && _catsCache.isNotEmpty)
                          const Positioned.fill(child: _GlassUpdateShimmer()),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

// ── Row 2: Countries + Products (both tri-toggle) ────────────────
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _CardShell(
                title: 'Top Selling Countries',
                trailing: _TriToggleIcons(
                  view: _countryView,
                  onChanged: (v) => setState(() => _countryView = v),
                ),
                child: FutureBuilder<List<TopCountryRanked>>(
                  future: _fCountries,
                  builder: (context, snap) {
                    final waiting = snap.connectionState == ConnectionState.waiting;

                    if (waiting && _countriesCache.isEmpty) {
                      return const SizedBox(height: 260, child: _FancyDonutLoader());
                    }
                    if (snap.hasError && _countriesCache.isEmpty) {
                      return _Error(message: '${snap.error}', onRetry: _reloadAll);
                    }

                    final rows = snap.data ?? _countriesCache;

                    Widget content;
                    switch (_countryView) {
                      case _TriView.table:
                        content = _GenericRankedTable<TopCountryRanked>(
                          rows: rows,
                          labelTitle: 'COUNTRY',
                          label: (r) => r.countryName,
                          qty: (r) => r.totalQty,
                          amount: (r) => r.totalFinalPrice,
                          qtyPct: (r) => r.qtyPercentage,
                          amountPct: (r) => r.valuePercentage,
                        );
                        break;
                      case _TriView.amountPct:
                        content = _GenericHBarChart<TopCountryRanked>(
                          items: rows,
                          label: (r) => r.countryName,
                          valuePct: (r) => r.valuePercentage,
                          subtitleFor: (r) => 'Amount % : ${r.valuePercentage.toStringAsFixed(2)}',
                          variantKey: 'amount',
                        );
                        break;
                      case _TriView.qtyPct:
                        content = _GenericHBarChart<TopCountryRanked>(
                          items: rows,
                          label: (r) => r.countryName,
                          valuePct: (r) => r.qtyPercentage,
                          subtitleFor: (r) => 'Qty % : ${r.qtyPercentage.toStringAsFixed(2)}',
                          variantKey: 'qty',
                        );
                        break;
                    }

                    return Stack(
                      children: [
                        content,
                        if (_countriesLoading && _countriesCache.isNotEmpty)
                          const Positioned.fill(child: _GlassUpdateShimmer()),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _CardShell(
                title: 'Top Selling Products',
                trailing: _TriToggleIcons(
                  view: _productView,
                  onChanged: (v) => setState(() => _productView = v),
                ),
                child: FutureBuilder<List<TopProductRanked>>(
                  future: _fProducts,
                  builder: (context, snap) {
                    final waiting = snap.connectionState == ConnectionState.waiting;

                    if (waiting && _productsCache.isEmpty) {
                      return const SizedBox(height: 260, child: _FancyDonutLoader());
                    }
                    if (snap.hasError && _productsCache.isEmpty) {
                      return _Error(message: '${snap.error}', onRetry: _reloadAll);
                    }

                    final rows = snap.data ?? _productsCache;

                    Widget content;
                    switch (_productView) {
                      case _TriView.table:
                        content = _GenericRankedTable<TopProductRanked>(
                          rows: rows,
                          labelTitle: 'PRODUCT',
                          label: (r) => r.productName,
                          qty: (r) => r.totalQty,
                          amount: (r) => r.totalFinalPrice,
                          qtyPct: (r) => r.qtyPercentage,
                          amountPct: (r) => r.valuePercentage,
                        );
                        break;
                      case _TriView.amountPct:
                        content = _GenericHBarChart<TopProductRanked>(
                          items: rows,
                          label: (r) => r.productName,
                          valuePct: (r) => r.valuePercentage,
                          subtitleFor: (r) => 'Amount % : ${r.valuePercentage.toStringAsFixed(2)}',
                          variantKey: 'amount',
                        );
                        break;
                      case _TriView.qtyPct:
                        content = _GenericHBarChart<TopProductRanked>(
                          items: rows,
                          label: (r) => r.productName,
                          valuePct: (r) => r.qtyPercentage,
                          subtitleFor: (r) => 'Qty % : ${r.qtyPercentage.toStringAsFixed(2)}',
                          variantKey: 'qty',
                        );
                        break;
                    }

                    return Stack(
                      children: [
                        content,
                        if (_productsLoading && _productsCache.isNotEmpty)
                          const Positioned.fill(child: _GlassUpdateShimmer()),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
class _HLayout {
  const _HLayout({
    required this.plotLeft,
    required this.plotTop,
    required this.plotRight,
    required this.plotBottom,
    required this.plotWidth,
    required this.plotHeight,
    required this.leftColMax,
  });
  final double plotLeft, plotTop, plotRight, plotBottom, plotWidth, plotHeight, leftColMax;
}

// Top-level (not static) so the analyzer won’t think it’s a constructor.
_HLayout _computeHBarLayout(
    Size size,
    double leftMax,
    double top,
    double bottom,
    ) {
  final plotTop = top;
  final plotBottom = size.height - bottom;
  final plotLeft = 16.0 + leftMax;     // reserve room for left labels
  final plotRight = size.width - 16.0; // right gutter
  return _HLayout(
    plotLeft: plotLeft,
    plotTop: plotTop,
    plotRight: plotRight,
    plotBottom: plotBottom,
    plotWidth: plotRight - plotLeft,
    plotHeight: plotBottom - plotTop,
    leftColMax: leftMax,
  );
}





// ================= Top AMs + Top Customers (cards + controls + tables) =================

class TopAmsAndCustomersSection extends StatefulWidget {
  const TopAmsAndCustomersSection({super.key, required this.api});
  final AnalyticsApi api;

  @override
  State<TopAmsAndCustomersSection> createState() =>
      _TopAmsAndCustomersSectionState();
}

class _TopAmsAndCustomersSectionState extends State<TopAmsAndCustomersSection> {
// Top AMs (left card)
  int _amYear = DateTime.now().year;
  bool _amsChart = false;

// Top Customers (right card)
  QuickRange _custRange = QuickRange.ytd;
  bool _custChart = false;

// caches + loading flags (must live inside the State)
  List<TopAmRanked> _amsCache = const [];
  bool _amsLoading = false;

  List<TopCompanyRanked> _custCache = const [];
  bool _custLoading = false;

  late Future<List<TopAmRanked>> _futureAms;
  late Future<List<TopCompanyRanked>> _futureCustomers;

  @override
  void initState() {
    super.initState();
    _futureAms = _loadAms();
    _futureCustomers = _loadCustomers();
  }

  Future<List<TopAmRanked>> _loadAms() {
    setState(() => _amsLoading = true);
    return widget.api
        .buildTopAms(year: _amYear, duration: '1Y', amNames: _amNames, limit: 14)
        .then((v) {
      setState(() {
        _amsCache = v;
        _amsLoading = false;
      });
      return v;
    });
  }

  Future<List<TopCompanyRanked>> _loadCustomers() {
    setState(() => _custLoading = true);
    return widget.api
        .buildTopCompanies(_custRange.api, year: null, limit: 10)
        .then((v) {
      setState(() {
        _custCache = v;
        _custLoading = false;
      });
      return v;
    });
  }

  void _setAmYear(int y) {
    setState(() {
      _amYear = y;
      _futureAms = _loadAms();
    });
  }

  void _setCustRange(QuickRange r) {
    setState(() {
      _custRange = r;
      _futureCustomers = _loadCustomers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentYear = DateTime.now().year;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
// ── Left: Top AMs ───────────────────────────────────────────────
        Expanded(
          child: _CardShell(
            title: 'Top AMs $_amYear',
            trailing: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _YearDropdown(year: _amYear, onChanged: _setAmYear),
                _ToggleIcons(
                  isChart: _amsChart,
                  onGrid: () => setState(() => _amsChart = false),
                  onChart: () => setState(() => _amsChart = true),
                ),
              ],
            ),
            child: FutureBuilder<List<TopAmRanked>>(
              future: _futureAms,
              builder: (context, snap) {
                final waiting = snap.connectionState == ConnectionState.waiting;

                if (waiting && _amsCache.isEmpty) {
                  return const SizedBox(height: 280, child: _FancyDonutLoader());
                }
                if (snap.hasError && _amsCache.isEmpty) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () => setState(() => _futureAms = _loadAms()),
                  );
                }

                final rows = snap.data ?? _amsCache;

                final content = _amsChart
                    ? _TopAmsChart(rows: rows, )
                    : _CompactRankedTable<TopAmRanked>(
                  rows: rows,
                  labelTitle: 'AM',
                  label: (r) => _amLabelForUi(r.amLabel),
                  qty: (r) => r.totalQty,
                  amount: (r) => r.totalFinalPrice,
                  qtyPct: (r) => r.qtyPercentage,
                  amountPct: (r) => r.valuePercentage,
                );



                return Stack(
                  children: [
                    content,
                    if (_amsLoading && _amsCache.isNotEmpty)
                      const Positioned.fill(child: _GlassUpdateShimmer()),
                  ],
                );
              },
            ),
          ),
        ),

        const SizedBox(width: 12),

// ── Right: Top Customers ────────────────────────────────────────
        Expanded(
          child: _CardShell(
            title: 'Top Customers $currentYear',
            trailing: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _RangeSegmented(active: _custRange, onChanged: _setCustRange),
                _ToggleIcons(
                  isChart: _custChart,
                  onGrid: () => setState(() => _custChart = false),
                  onChart: () => setState(() => _custChart = true),
                ),
              ],
            ),
            child: FutureBuilder<List<TopCompanyRanked>>(
              future: _futureCustomers,
              builder: (context, snap) {
                final waiting = snap.connectionState == ConnectionState.waiting;

                if (waiting && _custCache.isEmpty) {
                  return const SizedBox(height: 280, child: _FancyDonutLoader());
                }
                if (snap.hasError && _custCache.isEmpty) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () =>
                        setState(() => _futureCustomers = _loadCustomers()),
                  );
                }

                final rows = snap.data ?? _custCache;

                final content = _custChart
                    ? _TopCustomersChart(rows: rows, )
                    : _CompactRankedTable<TopCompanyRanked>(
                  rows: rows,
                  labelTitle: 'CUSTOMER',
                  label: (r) => r.companyName,
                  qty: (r) => r.totalQty,
                  amount: (r) => r.totalFinalPrice,
                  qtyPct: (r) => r.qtyPercentage,
                  amountPct: (r) => r.valuePercentage,
                );




                return Stack(
                  children: [
                    content,
                    if (_custLoading && _custCache.isNotEmpty)
                      const Positioned.fill(child: _GlassUpdateShimmer()),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}


// caches + loading flags
List<TopAmRanked> _amsCache = const [];
bool _amsLoading = false;
// caches to enable “refresh overlay” without losing old data
List<SalesMatrixEntry> _matrixCache = const [];
List<MonthlyPoint> _monthlyCache = const [];
// Keeps content comfortable on tiny & huge laptops.
// - Centers content and caps max width on very wide screens.
// - Adds adaptive side gutters so nothing kisses the bezel.
// - Wraps with SafeArea to avoid taskbar/notch collisions.
class _ResponsiveViewport extends StatelessWidget {
  const _ResponsiveViewport({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;

    // Side padding scales with width (12 → 24).
    final side = w < 900 ? 12.0 : 16.0 + ((w - 900) / 600).clamp(0, 8);
    // Cap max page width so huge monitors don’t stretch rows awkwardly.
    const maxPageWidth = 1440.0;


    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxPageWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: side, vertical: 8),
            child: child,
          ),
        ),
      ),
    );
  }
}
// ======================== PAGE ========================

class AnalyticsDashboardPage extends StatefulWidget {
  const AnalyticsDashboardPage({super.key});


  @override
  State<AnalyticsDashboardPage> createState() =>
      _AnalyticsDashboardPageState();
}

class _AnalyticsDashboardPageState extends State<AnalyticsDashboardPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _api = AnalyticsApi();
  static const _loginEmail = 'test@gmail.com';
  static const _loginPassword =
      '6d24bfe77dfe2f83a94af455da3fc7c9:b62b0bba7744a5db81d6efe3e2993528';
// ensure we login only once
  Future<void>? _loginOnce;

  final ScrollController _scroll = ScrollController();

// Overall KPIs
  late Future<OverallSalesData> _futureOverall;

// ===== SPLIT THE STATE =====
// Separate the year used by GAUGES / SALES TRACKER and the year used by
// QUARTERLY SALES so changing one does not affect the other modules.

// Year for Gauges + Sales Tracker
  int _year = DateTime.now().year;

// Year for Quarterly Sales module ONLY
  int _qsYear = DateTime.now().year;

// Gauge-only selectors
  int _gMonth = DateTime.now().month; // 1..12 (Gauge)
  int _gQuarter = ((DateTime.now().month - 1) ~/ 3) + 1; // 1..4  (Gauge)

// Sales Tracker-only selectors
  int _stMonth = DateTime.now().month; // 1..12 (Sales Tracker)
  int _stQuarter = ((DateTime.now().month - 1) ~/ 3) + 1; // 1..4  (Sales Tracker)

// Chart toggles
  bool _showMonthlyChart = false;
  Metric _metric = Metric.valueUSD;
// ===== Export / share =====
  final GlobalKey _captureKey = GlobalKey(); // wrap the ListView with this

  Future<Uint8List?> _capturePng() async {
    final boundary = _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final ui.Image image = await boundary.toImage(pixelRatio: 2.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _exportPng() async {
    final png = await _capturePng();
    if (png == null) return;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/dashboard_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(png, flush: true);
    await Share.shareXFiles([XFile(file.path)], text: 'My Sales Dashboard');
    _maybeAskForRating();
  }

  Future<void> _exportPdf() async {
    final png = await _capturePng();
    if (png == null) return;
    final doc = pw.Document();
    final img = pw.MemoryImage(png);
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(18),
        build: (ctx) => pw.Center(
          child: pw.FittedBox(
            child: pw.Image(img),
            fit: pw.BoxFit.contain,
          ),
        ),
      ),
    );
    final bytes = await doc.save();
    await Printing.sharePdf(bytes: bytes, filename: 'dashboard.pdf');
    _maybeAskForRating();
  }

// ===== Light “rate us” nudge after a successful export =====
  final InAppReview _inAppReview = InAppReview.instance;
  int _exportCount = 0;

  Future<void> _maybeAskForRating() async {
    _exportCount++;
    if (_exportCount == 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Exported! If this helped, would you rate the dashboard?'),
          action: SnackBarAction(
            label: 'Rate',
            onPressed: () async {
              if (await _inAppReview.isAvailable()) {
                await _inAppReview.requestReview();
              }
            },
          ),
        ),
      );
    }
  }

// ===== Persist two high-impact preferences (users love this) =====
  Future<void> _savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('showMonthlyChart', _showMonthlyChart);
    await p.setInt('metricIdx', _metric.index);
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _showMonthlyChart = p.getBool('showMonthlyChart') ?? _showMonthlyChart;
      final idx = p.getInt('metricIdx');
      if (idx != null && idx >= 0 && idx < Metric.values.length) {
        _metric = Metric.values[idx];
      }
    });
  }


// Data futures
  late Future<List<MonthlyPoint>> _futureSales; // QUARTERLY SALES
  late Future<List<TopCompanyRanked>> _futureTop;
  late Future<List<SalesMatrixEntry>> _futureMatrix;

// AM Sales Target vs Sales for Gauges
  late Future<AmSalesTargetYear> _futureAmTarget;

// Top customers
  DurationFilter _duration = DurationFilter.ytd;
  bool _topAsChart = true;

  @override
  void initState() {
    super.initState();
    _futureOverall = _loadOverall();
    _futureSales = _loadSales(); // uses _qsYear
    _futureMatrix = _loadMatrix();
    _futureAmTarget = _loadAmTarget();
  }



  Future<void> _ensureLogin() {
// First call performs the network login; all others reuse the same Future
    return _loginOnce ??= _api.login(email: _loginEmail, password: _loginPassword);
  }

  Future<OverallSalesData> _loadOverall() async {
    await _ensureLogin();
    return _api.getOverallSales();
  }

// QUARTERLY SALES data loader — isolated by _qsYear
  Future<List<MonthlyPoint>> _loadSales() async {
    await _ensureLogin();
    final v = await _api.buildMonthlySeries(_qsYear);
    if (mounted) setState(() => _monthlyCache = v);
    return v;
  }
  Future<List<TopCompanyRanked>> _loadTop() async {
    await _ensureLogin();
    return _api.buildTopCompanies(_duration.apiParam, limit: 10);
  }


  Future<List<SalesMatrixEntry>> _loadMatrix() async {
    await _ensureLogin();
    final v = await _api.fetchSalesMatrix(_year);
    if (mounted) setState(() => _matrixCache = v);
    return v;
  }

// ---------- AM Target loader for Gauges ----------
  Future<AmSalesTargetYear> _loadAmTarget() async {
    await _ensureLogin();
    return _api.getAmSalesTarget(year: _year);
  }

  /// Change GAUGE + SALES TRACKER year (does **not** touch Quarterly Sales)
  void _reloadYear(int y) => setState(() {
    _year = y;
    _futureOverall =
        _loadOverall(); // overall doesn't use year but keep consistent
    _futureMatrix = _loadMatrix();
    _futureAmTarget = _loadAmTarget();
// NOTE: _futureSales is **not** reloaded here to keep modules independent
  });
// Quarterly Sales → visible columns in the TABLE view (multi-select)
  Set<Metric> _qsCols = {
    Metric.valueUSD,   // Amount ($)
    Metric.amountPct,  // Amount (%)
    Metric.qtyPct,     // Qty (%)
    Metric.qty,        // QTY
  };

  /// Change QUARTERLY SALES year ONLY
  void _reloadQsYear(int y) => setState(() {
    _qsYear = y;
    _futureSales = _loadSales();
  });

  void _reloadTop(DurationFilter d) => setState(() {
    _duration = d;
    _futureTop = _loadTop();
  });

  @override
  Widget build(BuildContext context) {
    final title = GoogleFonts.inter(fontSize: 22, fontWeight: FontWeight.w800);
    super.build(context);

// NEW: compact theme for tighter DataTables + cards
    final base = Theme.of(context);
    final compact = base.copyWith(
      visualDensity: VisualDensity.compact,
      dataTableTheme: base.dataTableTheme.copyWith(
        headingRowHeight: 34,
        dataRowMinHeight: 32,
        dataRowMaxHeight: 36,
        dividerThickness: 1,                 // cleaner row lines
        horizontalMargin: 10,
        columnSpacing: 12,                   // slightly tighter
        headingTextStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w800,
          color: Colors.grey[700],
          fontSize: 12,
        ),
        dataTextStyle: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      cardTheme: base.cardTheme.copyWith(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );


    return Theme(
      data: compact,
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: ListView(
          controller: _scroll,
          cacheExtent: MediaQuery.of(context).size.height * 2, // prebuild ahead/behind
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
          children: <Widget>[

// ======= KPI row (Overall Sales) =======
            FutureBuilder<OverallSalesData>(
              future: _futureOverall,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const _KpiSkeletonRow();
                }
                if (snap.hasError) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () =>
                        setState(() => _futureOverall = _loadOverall()),
                  );
                }
                final data = snap.data!;
                final monthName = _monthName(DateTime.now().month);
                final qLabel = 'Q${((DateTime.now().month - 1) ~/ 3) + 1}';

                return _KpiRow(cards: [
                  _KpiSpec(
                      title: 'This Week',
                      value: _money(data.thisWeek.totalFinalPrice)),
                  _KpiSpec(
                      title: 'Last Week',
                      value: _money(data.lastWeek.totalFinalPrice)),
                  _KpiSpec(
                      title: '$monthName Sales',
                      value: _money(data.currentMonth.totalFinalPrice)),
                  _KpiSpec(
                      title: '$qLabel Sales',
                      value: _money(data.currentQuarter.totalFinalPrice)),
                  _KpiSpec(
                      title: 'YTD Sales',
                      value: _money(data.currentYear.totalFinalPrice)),
                  _KpiSpec(
                      title: 'Total Sales',
                      value: _money(data.overallSales.totalFinalPrice)),
                ]);
              },
            ),

            const SizedBox(height: 12),

// ======= Month / Quarter / Year Gauges (uses _gMonth/_gQuarter) =======
            FutureBuilder<AmSalesTargetYear>(
              future: _futureAmTarget,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const _GaugeSkeletonRow();
                }
                if (snap.hasError || !snap.hasData) {
                  return _Error(
                    message: '${snap.error ?? 'No data'}',
                    onRetry: () =>
                        setState(() => _futureAmTarget = _loadAmTarget()),
                  );
                }

                final yearData = snap.data!;

// Month (from gauge-only state)
                final monthIdxInQ = ((_gMonth - 1) % 3) + 1; // 1..3
                final qForMonth = ((_gMonth - 1) ~/ 3) + 1;
                final mBucket =
                yearData.quarter(qForMonth).month(monthIdxInQ);
                final monthTotals = (mBucket.sales, mBucket.target);

// Quarter (from gauge-only state)
                final qBucket = yearData.quarter(_gQuarter);
                final quarterTotals = (qBucket.sales, qBucket.target);

// Year
                final yearTotals = (
                yearData.q1.sales +
                    yearData.q2.sales +
                    yearData.q3.sales +
                    yearData.q4.sales,
                yearData.q1.target +
                    yearData.q2.target +
                    yearData.q3.target +
                    yearData.q4.target
                );

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _GaugeCardCompact(
                        title: '${_monthName(_gMonth)} M$_gMonth',
                        percent: _safePct(monthTotals),
                        leftLabel: 'Sales: ${_money(monthTotals.$1)}',
                        rightLabel: 'Target: ${_money(monthTotals.$2)}',
                        bottomControls: _MonthChips(
                          month: _gMonth,
                          onChanged: (m) => setState(() {
                            _gMonth = m;
                            _gQuarter =
                                ((m - 1) ~/ 3) + 1; // keep gauge quarter in sync
                          }),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _GaugeCardCompact(
                        title: 'Q$_gQuarter',
                        percent: _safePct(quarterTotals),
                        leftLabel: 'Sales: ${_money(quarterTotals.$1)}',
                        rightLabel: 'Target: ${_money(quarterTotals.$2)}',
                        bottomControls: _QuarterChips(
                          quarter: _gQuarter,
                          onChanged: (q) => setState(() => _gQuarter = q),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _GaugeCardCompact(
                        title: '$_year',
                        percent: _safePct(yearTotals),
                        leftLabel: 'Sales: ${_money(yearTotals.$1)}',
                        rightLabel: 'Target: ${_money(yearTotals.$2)}',
                        bottomControls:
                        _YearPill(value: _year, onChanged: _reloadYear),
                      ),
                    ),
                  ],
                );
              },
            ),

            const SizedBox(height: 16),

// show skeleton only if NO data yet; otherwise shimmer while refreshing

// ===== Sales Tracker (uses _stMonth/_stQuarter) =====
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text('Sales Tracker', style: title),
                const SizedBox(width: 10),
                _MonthChips(
                  month: _stMonth,
                  onChanged: (m) => setState(() {
                    _stMonth = m;
                    _stQuarter =
                        ((m - 1) ~/ 3) + 1; // ONLY Sales Tracker state sync
                  }),
                ),
                _QuarterChips(
                  quarter: _stQuarter,
                  onChanged: (q) => setState(() => _stQuarter = q),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FutureBuilder<List<SalesMatrixEntry>>(
              future: _futureMatrix,
              builder: (context, snap) {
                final waiting = snap.connectionState == ConnectionState.waiting;

                if (waiting && _matrixCache.isEmpty) {
                  return const SizedBox(
                    height: 220,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError && _matrixCache.isEmpty) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () => setState(() => _futureMatrix = _loadMatrix()),
                  );
                }

                final items = snap.data ?? _matrixCache;
                final rows  = _buildAmRows(items, _stMonth, _stQuarter);

                final content = _SalesTrackerCard(
                  rows: rows,
                  monthLabel: '${_monthName(_stMonth)} Sales',
                  quarterLabel: 'Q$_stQuarter Sales',
                );

                return Stack(
                  children: [
                    content,
                    if (waiting && items.isNotEmpty)
                      const Positioned.fill(child: _GlassUpdateShimmer()),
                  ],
                );
              },
            ),

// ===== Quarterly Sales (table vs chart) — INDEPENDENT YEAR =====
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Quarterly Sales $_qsYear', style: title),
                _YearPill(value: _qsYear, onChanged: _reloadQsYear),
                _MetricSegmented(
                    value: _metric,
                    onChanged: (m) => setState(() => _metric = m)),
                _ModeIcon(
                  active: !_showMonthlyChart,
                  icon: Icons.grid_on_rounded,
                  tooltip: 'Table',
                  onTap: () => setState(() => _showMonthlyChart = false),
                ),
                _ModeIcon(
                  active: _showMonthlyChart,
                  icon: Icons.bar_chart_rounded,
                  tooltip: 'Graph',
                  onTap: () => setState(() => _showMonthlyChart = true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FutureBuilder<List<MonthlyPoint>>(
              future: _futureSales,
              builder: (context, snap) {
                final waiting = snap.connectionState == ConnectionState.waiting;

                if (waiting && _monthlyCache.isEmpty) {
                  return const SizedBox(
                    height: 280,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError && _monthlyCache.isEmpty) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () => setState(() => _futureSales = _loadSales()),
                  );
                }

// make a copy before sorting so we don't mutate the snapshot
                final series = List<MonthlyPoint>.from(snap.data ?? _monthlyCache)
                  ..sort((a, b) => a.monthIndex.compareTo(b.monthIndex));

                final content = _showMonthlyChart
                    ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: _MonthlyChartWithLegend(
                      series: series,
                      metric: _metric,
                      height: 260,
                    ),
                  ),
                )
                    : _SalesTable(series: series);

                return Stack(
                  children: [
                    content,
                    if (waiting && series.isNotEmpty)
                      const Positioned.fill(child: _GlassUpdateShimmer()),
                  ],
                );
              },
            ),


            const SizedBox(height: 20),

            TopAmsAndCustomersSection(api: _api),

            const SizedBox(height: 20),

// ======= Unified Top Sales Cluster (one shared range bar) =======
            TopSalesCluster(api: _api),


            const SizedBox(height: 28),
          ],
        ),
      ),
    );
  }

// ---------- compute AM rows from matrix ----------
  List<_AmTrackerRow> _buildAmRows(
      List<SalesMatrixEntry> list, int month1, int quarter1) {
    final monthIdxInQ = ((month1 - 1) % 3) + 1; // 1..3
    final rows = <_AmTrackerRow>[];

    for (final e in list) {
      final y = e.yearData;
      final q1 = y.q1, q2 = y.q2, q3 = y.q3, q4 = y.q4;
      final quarter = y.quarter(quarter1);
      final month = quarter.month(monthIdxInQ);

      final yearTarget = q1.target + q2.target + q3.target + q4.target;
      final yearSales = q1.sales + q2.sales + q3.sales + q4.sales;

      rows.add(_AmTrackerRow(
        amId: e.amId,
        amName: _amName[e.amId] ?? _displayAm(e.amId),
        monthSales: month.sales,
        monthTarget: month.target,
        quarterSales: quarter.sales,
        quarterTarget: quarter.target,
        yearSales: yearSales,
        yearTarget: yearTarget,
      ));
    }

    rows.sort((a, b) => b.quarterSales.compareTo(a.quarterSales));
    return rows;
  }

  static String _displayAm(String id) {
    if (id.isEmpty) return 'Account Manager';
    if (id.length <= 6) return 'AM $id';
    return 'AM ${id.substring(id.length - 6)}';
  }
}

// ===================== KPI widgets =====================

class _KpiSpec {
  final String title;
  final String value;
  const _KpiSpec({required this.title, required this.value});
}

class _KpiRow extends StatelessWidget {
  const _KpiRow({required this.cards});
  final List<_KpiSpec> cards;

  double _rowHeight(BuildContext context) {
    final scale = MediaQuery.of(context).textScaler.scale(1.0);
    // Base ≈ 76; grow with text scale, but keep sane bounds
    return (76 * scale).clamp(70.0, 110.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, b) {
      final cw = b.maxWidth;
      final cross = cw >= 1200 ? 6 : (cw >= 800 ? 3 : 2);

      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: cards.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cross,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: _rowHeight(context), // <-- taller & scale-aware
        ),
        // clamp aggressive OS text scaling inside each tile
        itemBuilder: (_, i) => _withClampedTextScale(
          context,
          _KpiCard(spec: cards[i]),
        ),
      );
    });
  }
}


class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.spec});
  final _KpiSpec spec;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: LayoutBuilder(builder: (_, c) {
          final h = c.maxHeight;                // tile height from grid
          final titleSize = (h * 0.18).clamp(11.0, 14.0).toDouble();
          final valueSize = (h * 0.34).clamp(18.0, 24.0).toDouble();

          final titleStyle = GoogleFonts.inter(
            fontSize: titleSize,
            fontWeight: FontWeight.w700,
            color: Colors.grey[700],
            height: 1.0,
          );
          final valueStyle = GoogleFonts.inter(
            fontSize: valueSize,
            fontWeight: FontWeight.w800,
            height: 1.05, // tighter so we don’t spill
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(spec.title, style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 6),
              Text(spec.value, style: valueStyle, maxLines: 1, overflow: TextOverflow.fade),
            ],
          );
        }),
      ),
    );
  }
}


class _KpiSkeletonRow extends StatelessWidget {
  const _KpiSkeletonRow();
  @override
  Widget build(BuildContext context) {
    Widget box() => Card(
      elevation: 1,
      shape:
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(height: 64, padding: const EdgeInsets.all(12)),
    );

    return LayoutBuilder(builder: (context, b) {
      final cross = b.maxWidth >= 1200 ? 6 : (b.maxWidth >= 800 ? 3 : 2);
      return GridView.count(
        crossAxisCount: cross,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: b.maxWidth >= 1200 ? 3.8 : 3.2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: List.generate(6, (_) => box()),
      );
    });
  }
}
// ====== SKELETON PRIMITIVES (for gauges, sales tracker, quarterly) ======
class _ShimmerBox extends StatefulWidget {
  const _ShimmerBox({this.width = double.infinity, required this.height, this.radius = 8});
  final double width;
  final double height;
  final double radius;
  @override
  State<_ShimmerBox> createState() => _ShimmerBoxState();
}
class _ShimmerBoxState extends State<_ShimmerBox> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(-1.3 + _c.value * 2.6, -0.25),
              end: Alignment(1.3 + _c.value * 2.6, 0.25),
              colors: const [Color(0xFFE5E7EB), Color(0xFFF3F4F6), Color(0xFFE5E7EB)],
              stops: const [0.05, 0.5, 0.95],
            ),
          ),
        );
      },
    );
  }
}

class _SkeletonPills extends StatelessWidget {
  const _SkeletonPills({required this.count, this.w = 48, this.h = 24});
  final int count; final double w; final double h;
  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8, runSpacing: 8,
      children: List.generate(
        count, (_) => _ShimmerBox(width: w, height: h, radius: 10),
      ),
    );
  }
}

class _AmIdentitySkeleton extends StatelessWidget {
  const _AmIdentitySkeleton();
  @override
  Widget build(BuildContext context) {
    return Row(children: const [
      CircleAvatar(radius: 20, backgroundColor: Color(0xFFE5E7EB)),
      SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ShimmerBox(height: 14, radius: 6),
            SizedBox(height: 6),
            _ShimmerBox(width: 120, height: 12, radius: 6),
          ],
        ),
      ),
    ]);
  }
}

// ---- GAUGE skeletons (replaces the spinner card) ----
class _GaugeSkeletonRow extends StatelessWidget {
  const _GaugeSkeletonRow();
  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        Expanded(child: _GaugeSkeletonCard()),
        SizedBox(width: 12),
        Expanded(child: _GaugeSkeletonCard()),
        SizedBox(width: 12),
        Expanded(child: _GaugeSkeletonCard()),
      ],
    );
  }
}

class _GaugeSkeletonCard extends StatelessWidget {
  const _GaugeSkeletonCard();
  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Stack(
          children: const [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: _ShimmerBox(width: 120, height: 18, radius: 6)),
                SizedBox(height: 12),
                SizedBox(height: 150, child: _FancyDonutLoader()),
                SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 6,
                  children: const [
                    _ShimmerBox(width: 160, height: 14, radius: 6),
                    _ShimmerBox(width: 160, height: 14, radius: 6),
                  ],
                ),

                SizedBox(height: 12),
                _SkeletonPills(count: 6, w: 36),
              ],
            ),
            Positioned.fill(child: _GlassUpdateShimmer()),
          ],
        ),
      ),
    );
  }
}

// ---- SALES TRACKER skeleton ----
class _SalesTrackerSkeleton extends StatelessWidget {
  const _SalesTrackerSkeleton({this.rows = 6});
  final int rows;
  @override
  Widget build(BuildContext context) {
    final header = Colors.grey.shade100;
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
        child: Stack(
          children: [
            Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(color: header, borderRadius: BorderRadius.circular(8)),
                  child: Row(children: const [
                    Expanded(flex: 4, child: _ShimmerBox(height: 14, radius: 6)),
                    Expanded(flex: 5, child: Center(child: _ShimmerBox(width: 120, height: 14, radius: 6))),
                    Expanded(flex: 5, child: Center(child: _ShimmerBox(width: 120, height: 14, radius: 6))),
                    Expanded(flex: 5, child: Center(child: _ShimmerBox(width: 120, height: 14, radius: 6))),
                  ]),
                ),
                const SizedBox(height: 6),
                const Divider(height: 1),
                const SizedBox(height: 6),
                for (int i = 0; i < rows; i++) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Row(children: const [
                      Expanded(flex: 4, child: _AmIdentitySkeleton()),
                      SizedBox(width: 6),
                      Expanded(flex: 5, child: _ShimmerBox(height: 22, radius: 6)),
                      SizedBox(width: 6),
                      Expanded(flex: 5, child: _ShimmerBox(height: 22, radius: 6)),
                      SizedBox(width: 6),
                      Expanded(flex: 5, child: _ShimmerBox(height: 22, radius: 6)),
                    ]),
                  ),
                ],
                const SizedBox(height: 6),
                const _SkeletonPills(count: 6, w: 60, h: 16),
              ],
            ),
            const Positioned.fill(child: _GlassUpdateShimmer()),
          ],
        ),
      ),
    );
  }
}

// ---- QUARTERLY SALES skeletons ----
class _MonthlyChartSkeleton extends StatelessWidget {
  const _MonthlyChartSkeleton({this.height = 260});
  final double height;
  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(
          children: [
            SizedBox(
              height: height,
              child: LayoutBuilder(builder: (_, c) {
                final barCount = (c.maxWidth ~/ 34).clamp(6, 12);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(barCount, (i) {
                    final h = (i % 5 + 2) * (height / 10);
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: _ShimmerBox(height: h, width: 16, radius: 4),
                    );
                  }),
                );
              }),
            ),
            const SizedBox(height: 8),
            const _SkeletonPills(count: 4, w: 40, h: 14),
          ],
        ),
      ),
    );
  }
}

class _MonthlyTableSkeleton extends StatelessWidget {
  const _MonthlyTableSkeleton({this.rows = 8});
  final int rows;
  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(children: const [
              Expanded(child: _ShimmerBox(height: 14, radius: 6)),
              SizedBox(width: 10),
              Expanded(flex: 2, child: _ShimmerBox(height: 14, radius: 6)),
              SizedBox(width: 10),
              Expanded(child: _ShimmerBox(height: 14, radius: 6)),
              SizedBox(width: 10),
              Expanded(child: _ShimmerBox(height: 14, radius: 6)),
              SizedBox(width: 10),
              Expanded(child: _ShimmerBox(height: 14, radius: 6)),
            ]),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 10),
            for (int i = 0; i < rows; i++) ...[
              Row(children: const [
                _ShimmerBox(width: 28, height: 12, radius: 6),
                SizedBox(width: 10),
                Expanded(flex: 2, child: _ShimmerBox(height: 12, radius: 6)),
                SizedBox(width: 10),
                Expanded(child: _ShimmerBox(height: 12, radius: 6)),
                SizedBox(width: 10),
                Expanded(child: _ShimmerBox(height: 12, radius: 6)),
                SizedBox(width: 10),
                Expanded(child: _ShimmerBox(height: 12, radius: 6)),
              ]),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}



class _GaugeCardCompact extends StatelessWidget {
  const _GaugeCardCompact({
    required this.title,
    required this.percent,
    required this.leftLabel,
    required this.rightLabel,
    required this.bottomControls,
  });

  final String title;
  final double percent;
  final String leftLabel;
  final String rightLabel;
  final Widget bottomControls;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: LayoutBuilder(builder: (context, c) {
          // Scale sizes from available width; keeps things comfy on small laptops.
          final w = c.maxWidth;
          final titleSize = (w * 0.06).clamp(16, 22).toDouble();
          final gaugeH    = (w * 0.40).clamp(120, 170).toDouble();
          final labelSize = (w * 0.045).clamp(13, 16).toDouble();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Text(
                  title,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w800,
                    fontSize: titleSize,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(height: gaugeH, child: _SpeedoGauge(percent: percent)),
              const SizedBox(height: 10),
              _GaugeKpisRow(
                left:  leftLabel,
                right: rightLabel,
              ),
              const SizedBox(height: 10),
              DefaultTextStyle.merge(
                style: GoogleFonts.inter(fontSize: labelSize),
                child: bottomControls,
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _GaugeKpisRow extends StatelessWidget {
  const _GaugeKpisRow({required this.left, required this.right});
  final String left, right;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
// Left label grows but will ellipsize if needed
        Expanded(
          child: Text(
            left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: const Color(0xFF1F2937),
            ),
          ),
        ),
        const SizedBox(width: 8),
// Right label also flexible, but right-aligned
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: const Color(0xFF374151),
              ),
            ),
          ),
        ),
      ],
    );
  }
}


/// Pretty, animated speedometer style gauge.
/// `percent` expected on 0..200 scale (we clamp).
class _SpeedoGauge extends StatefulWidget {
  const _SpeedoGauge({required this.percent});
  final double percent;

  @override
  State<_SpeedoGauge> createState() => _SpeedoGaugeState();
}

class _SpeedoGaugeState extends State<_SpeedoGauge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
  late Animation<double> _anim;
  double _current = 0.0;
  bool _firstRun = true;

  static double _clamp(double v) => v.clamp(0.0, 200.0).toDouble();

  @override
  void initState() {
    super.initState();
// first appearance: sweep from 0 → target (with a gentle overshoot)
    final target = _clamp(widget.percent);
    _animateTo(target, from: 0.0);
    _ctrl.forward();
    _current = target;
  }

  @override
  void didUpdateWidget(covariant _SpeedoGauge old) {
    super.didUpdateWidget(old);
    final target = _clamp(widget.percent);
    if ((target - _current).abs() > 0.1) {
      _animateTo(target, from: _current);
      _ctrl
        ..stop()
        ..reset()
        ..forward();
      _current = target;
      _firstRun = false;
    }
  }

  void _animateTo(double target, {required double from}) {
// subtle mechanical overshoot: +6% of travel, capped, then settle
    final travel = (target - from).abs();
    final over = _clamp(target + math.min(8.0, travel * 0.06));

    _anim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: from, end: over)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 70,
      ),
      TweenSequenceItem(
        tween: Tween(begin: over, end: target)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 30,
      ),
    ]).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _GaugeBandsPainter()),
          CustomPaint(painter: _GaugeTicksPainter()),
          CustomPaint(painter: _NeedlePainter(percent: _anim.value)),
          _StatusBadgeFixed(percent: _anim.value),
        ],
      ),
    );
  }
}

// ---- Static bands painter (background arcs) ----
class _GaugeBandsPainter extends CustomPainter {
// Updated colors per your map:
// red=bad, orange=poor, yellow=okay, light-green=good,
// little-dark-green=excellent, dark-green=outstanding
  static const bands = <Color>[
    Color(0xFFEF4444), // red
    Color(0xFFF59E0B), // orange
    Color(0xFFFCD34D), // yellow
    Color(0xFF34D399), // light green
    Color(0xFF10B981), // little dark green
    Color(0xFF059669), // dark green
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) * 0.95 / 2;
    final center = Offset(size.width / 2, size.height * 0.98);
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.butt;

    const totalSweep = math.pi;
    final segSweep = totalSweep / bands.length;

    var start = math.pi;
    for (int i = 0; i < bands.length; i++) {
      paint.color = bands[i];
      canvas.drawArc(rect, start, segSweep - 0.015, false, paint);
      start += segSweep;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ---- Tick marks & labels ----
class _GaugeTicksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) * 0.95 / 2;
    final center = Offset(size.width / 2, size.height * 0.98);

    const majors = [0, 25, 50, 75, 100, 150, 200];

    final tick = Paint()
      ..color = const Color(0xFF9CA3AF)
      ..strokeWidth = 1.3;

    for (final p in majors) {
      final a = math.pi + (p / 200.0) * math.pi;
      final cs = math.cos(a), sn = math.sin(a);

      final p1 = Offset(center.dx + (radius - 10) * cs,
          center.dy + (radius - 10) * sn);
      final p2 = Offset(center.dx + (radius + 8) * cs,
          center.dy + (radius + 8) * sn);
      canvas.drawLine(p1, p2, tick);

      final tp = TextPainter(
        text: TextSpan(
          text: '$p%',
          style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final labelOffset = Offset(
        center.dx + (radius + 20) * cs - tp.width / 2,
        center.dy + (radius + 20) * sn - tp.height / 2,
      );
      tp.paint(canvas, labelOffset);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ---- Animated needle painter ----
class _NeedlePainter extends CustomPainter {
  const _NeedlePainter({required this.percent});
  final double percent;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) * 0.95 / 2;
    final c = Offset(size.width / 2, size.height * 0.98);
    final angle = math.pi + (percent / 200.0) * math.pi;

    final len = r * 0.92;
    final baseRadius = r * 0.065;
    final tip =
    Offset(c.dx + len * math.cos(angle), c.dy + len * math.sin(angle));

    final leftBase = Offset(
      c.dx + baseRadius * math.cos(angle - math.pi / 2),
      c.dy + baseRadius * math.sin(angle - math.pi / 2),
    );
    final rightBase = Offset(
      c.dx + baseRadius * math.cos(angle + math.pi / 2),
      c.dy + baseRadius * math.sin(angle + math.pi / 2),
    );

    final path = Path()
      ..moveTo(leftBase.dx, leftBase.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(rightBase.dx, rightBase.dy)
      ..close();

    final needle = Paint()
      ..color = Colors.black87
      ..style = PaintingStyle.fill;

    canvas.drawPath(
      path.shift(const Offset(0.6, 0.6)),
      Paint()
        ..color = Colors.black.withOpacity(.12)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    canvas.drawPath(path, needle);

    canvas.drawCircle(c, baseRadius * 0.58, Paint()..color = Colors.black87);
    canvas.drawCircle(
      c,
      baseRadius * 0.58,
      Paint()
        ..color = Colors.white.withOpacity(.08)
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _NeedlePainter old) =>
      old.percent != percent;
}

// ---- FIXED status badge (never overlaps) ----
class _StatusBadgeFixed extends StatelessWidget {
  const _StatusBadgeFixed({required this.percent});
  final double percent;

  @override
  Widget build(BuildContext context) {
    final (label, color) = _statusFor(percent);
    return LayoutBuilder(builder: (context, b) {
      final r = math.min(b.maxWidth, b.maxHeight) * 0.95 / 2;
      final c = Offset(b.maxWidth / 2, b.maxHeight * 0.98);

// Place at top-center of arc (safe zone), slightly inside
      final angle = -math.pi / 2; // straight up
      final badgeR = r * 0.70;
      final dx = c.dx + badgeR * math.cos(angle);
      final dy = c.dy + badgeR * math.sin(angle);

      return Stack(children: [
        Positioned(
          left: (dx - 30).clamp(0.0, b.maxWidth - 120),
          top: (dy - 16).clamp(0.0, b.maxHeight - 24),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(.9), // solid background
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color),
              boxShadow: const [
                BoxShadow(
                  blurRadius: 6,
                  spreadRadius: 0,
                  offset: Offset(0, 1),
                  color: Color(0x1A000000),
                )
              ],
            ),
            child: Text(
              label,
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700, color: color, fontSize: 12),
            ),
          ),
        ),
      ]);
    });
  }

// Updated labels & thresholds
  static (String, Color) _statusFor(double p) {
    if (p < 25) return ('Bad', Color(0xFFEF4444)); // red
    if (p < 50) return ('Poor', Color(0xFFF59E0B)); // orange
    if (p < 75) return ('Okay', Color(0xFFFCD34D)); // yellow
    if (p < 100) return ('Good', Color(0xFF34D399)); // light green
    if (p < 150) return ('Excellent', Color(0xFF10B981)); // little dark green
    return ('Outstanding', Color(0xFF059669)); // dark green
  }
}

// ===================== Sales Tracker UI =====================

class _AmTrackerRow {
  final String amId;
  final String amName;
  final double monthSales, monthTarget;
  final double quarterSales, quarterTarget;
  final double yearSales, yearTarget;

  _AmTrackerRow({
    required this.amId,
    required this.amName,
    required this.monthSales,
    required this.monthTarget,
    required this.quarterSales,
    required this.quarterTarget,
    required this.yearSales,
    required this.yearTarget,
  });
}

class _SalesTrackerCard extends StatelessWidget {
  const _SalesTrackerCard(
      {required this.rows,
        required this.monthLabel,
        required this.quarterLabel});
  final List<_AmTrackerRow> rows;
  final String monthLabel;
  final String quarterLabel;

  @override
  Widget build(BuildContext context) {
    final header =
    GoogleFonts.inter(fontWeight: FontWeight.w700, color: Colors.grey[700]);

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
        child: Column(
          children: [
// compact header row like your mock
            Container(
              padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                      flex: 4,
                      child: Text('Account Manager', style: header)),
                  Expanded(
                      flex: 5,
                      child:
                      Center(child: Text(monthLabel, style: header))),
                  Expanded(
                      flex: 5,
                      child: Center(
                          child: Text(quarterLabel, style: header))),
                  Expanded(
                      flex: 5,
                      child: Center(
                          child: Text('Annual Sales', style: header))),
                ],
              ),
            ),
            const SizedBox(height: 6),

            ...rows.map((r) => _AmRow(r: r)),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text('Showing ${rows.length} account managers',
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        color: Colors.grey[700],
                        fontWeight: FontWeight.w600)),
              ),
            ),
            const SizedBox(height: 6),
            const _RagLegend(),
          ],
        ),
      ),
    );
  }
}

class _AmRow extends StatelessWidget {
  const _AmRow({required this.r});
  final _AmTrackerRow r;

  @override
  Widget build(BuildContext context) {
    final photoUrl =
        _amAvatar[r.amId] ?? 'https://i.pravatar.cc/100?u=${r.amId}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
// AM identity (compact, with dummy photo + green active dot)
          Expanded(
            flex: 4,
            child: Row(
              children: [
                _AvatarWithStatus(name: r.amName, url: photoUrl, active: true),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.amName,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.circle,
                              size: 10, color: Color(0xFF10B981)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Account Manager',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontSize: 12, color: Colors.grey),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

// Month (compact block)
          const SizedBox(width: 6),
          Expanded(
            flex: 5,
            child: _RagProgressBlock(
              sales: r.monthSales,
              target: r.monthTarget,
            ),
          ),

// Quarter
          const SizedBox(width: 6),
          Expanded(
            flex: 5,
            child: _RagProgressBlock(
              sales: r.quarterSales,
              target: r.quarterTarget,
            ),
          ),

// Year
          const SizedBox(width: 6),
          Expanded(
            flex: 5,
            child: _RagProgressBlock(
              sales: r.yearSales,
              target: r.yearTarget,
            ),
          ),
        ],
      ),
    );
  }
}

class _RagLegend extends StatelessWidget {
  const _RagLegend({super.key});
  @override
  Widget build(BuildContext context) {
    Widget dot(Color c) => Container(
        width: 10,
        height: 10,
        decoration:
        BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)));
    const colors = _RagProgressBlock.bandColors;
    const labels = ['0-25%', '25-50%', '50-75%', '75-100%', '100-150%', '150%+'];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 18,
        runSpacing: 8,
        children: List.generate(
          colors.length,
              (i) => Row(mainAxisSize: MainAxisSize.min, children: [
            dot(colors[i]),
            const SizedBox(width: 6),
            Text(labels[i],
                style: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

// === REPLACEMENT for old _RagProgressBlock (Stateless) ===
class _RagProgressBlock extends StatefulWidget {
  const _RagProgressBlock({required this.sales, required this.target});
  final double sales, target;

// Keep static so _RagLegend can continue using: _RagProgressBlock.bandColors
  static const bandColors = <Color>[
    Color(0xFFEF4444), // 0–25
    Color(0xFFF59E0B), // 25–50
    Color(0xFFFCD34D), // 50–75
    Color(0xFF34D399), // 75–100
    Color(0xFF10B981), // 100–150
    Color(0xFF059669), // 150–200
  ];

  @override
  State<_RagProgressBlock> createState() => _RagProgressBlockState();
}

class _RagProgressBlockState extends State<_RagProgressBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  late Animation<double> _curve =
  CurvedAnimation(parent: _c, curve: Curves.easeInOutCubic);

  double _fromPct = 0; // 0..200
  double _toPct = 0;   // 0..200

  double _calcPct(double sales, double target) {
    if (target <= 0) return sales > 0 ? 200.0 : 0.0;
    return (sales / target) * 100.0;
  }

  @override
  void initState() {
    super.initState();
    final p = _calcPct(widget.sales, widget.target).clamp(0.0, 200.0).toDouble();
    _fromPct = p;
    _toPct = p;
    _c.value = 1.0; // start “at rest”

  }

  @override
  void didUpdateWidget(covariant _RagProgressBlock old) {
    super.didUpdateWidget(old);
    final next = _calcPct(widget.sales, widget.target).clamp(0.0, 200.0).toDouble();
    if ((next - _toPct).abs() > 0.05) {
      _fromPct = _toPct;
      _toPct = next;
      _c
        ..value = 0
        ..forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
// No data? keep the clean neutral chip like before.
    if ((widget.sales == 0 || widget.sales.isNaN) &&
        (widget.target == 0 || widget.target.isNaN)) {
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Text(
            'No Sales & Target',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.grey[700],
            ),
          ),
        ),
      );
    }

    final c = Theme.of(context).colorScheme.primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ScaleStrip(),
        const SizedBox(height: 6),
        SizedBox(
          height: 22,
          child: LayoutBuilder(builder: (context, b) {
            final w = b.maxWidth;

            return AnimatedBuilder(
              animation: _curve,
              builder: (_, __) {
                final pct = ui.lerpDouble(_fromPct, _toPct, _curve.value)!;
                final x = (pct / 200.0) * w;

                return Stack(
                  children: [
// Color bands (static)
                    Row(
                      children: List.generate(
                        6,
                            (i) => Expanded(
                          child: Container(
                            margin: EdgeInsets.only(right: i == 5 ? 0 : 3),
                            decoration: BoxDecoration(
                              color: _RagProgressBlock.bandColors[i],
                              borderRadius: BorderRadius.horizontal(
                                left: i == 0 ? const Radius.circular(6) : Radius.zero,
                                right: i == 5 ? const Radius.circular(6) : Radius.zero,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
// Needle (animated)
                    Positioned(
                      left: (x - 1).clamp(0.0, w - 2),
                      top: 0,
                      bottom: 0,
                      child: Container(width: 2, color: Colors.black87),
                    ),
                  ],
                );
              },
            );
          }),
        ),
        const SizedBox(height: 6),
// NEW: Live status message synced to the moving needle
        AnimatedBuilder(
          animation: _curve,
          builder: (_, __) {
            final pct = ui.lerpDouble(_fromPct, _toPct, _curve.value)!;
// Reuse the exact gauge thresholds & colors:
            final (label, color) = _StatusBadgeFixed._statusFor(pct);

            return Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color),
                  boxShadow: const [
                    BoxShadow(
                      blurRadius: 6,
                      spreadRadius: 0,
                      offset: Offset(0, 1),
                      color: Color(0x1A000000),
                    ),
                  ],
                ),
                child: Text(
// e.g. "Good (92%)"
                  '$label (${pct.toStringAsFixed(0)}%)',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: color,
                    fontSize: 12,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),

// Sales / Target row (no animation — crisp and readable)
        Wrap(
          spacing: 16,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 6),
              Text('Sales: ${_money(widget.sales)}',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
            ]),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: Colors.grey[500],
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 6),
              Text('Target: ${_money(widget.target)}',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700, color: Colors.grey[800])),
            ]),
          ],
        ),
      ],
    );
  }
}

// Small compact segmented scale shown above each band (like image 2)
class _ScaleStrip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final items = const ['25%', '50%', '75%', '100%', '150%', '200%'];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: items
            .map((t) => Text(
          t,
          style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF6B7280)),
        ))
            .toList(),
      ),
    );
  }
}

class _MonthChips extends StatelessWidget {
  const _MonthChips({required this.month, required this.onChanged});
  final int month; // 1..12
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final months = const [
      'M1',
      'M2',
      'M3',
      'M4',
      'M5',
      'M6',
      'M7',
      'M8',
      'M9',
      'M10',
      'M11',
      'M12'
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: List.generate(12, (i) {
        final m = i + 1;
        final active = month == m;
        final c = Theme.of(context).colorScheme.primary;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onChanged(m),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: active ? c.withOpacity(.08) : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: active ? c : Colors.grey.shade300),
            ),
            child: Text(months[i],
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: active ? c : Colors.black87)),
          ),
        );
      }),
    );
  }
}

class _QuarterChips extends StatelessWidget {
  const _QuarterChips({required this.quarter, required this.onChanged});
  final int quarter; // 1..4
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: List.generate(4, (i) {
        final q = i + 1;
        final active = quarter == q;
        final c = Theme.of(context).colorScheme.primary;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onChanged(q),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: active ? c.withOpacity(.08) : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: active ? c : Colors.grey.shade300),
            ),
            child: Text('Q$q',
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: active ? c : Colors.black87)),
          ),
        );
      }),
    );
  }
}

// ===================== Monthly – table + chart =====================

class _YearPill extends StatelessWidget {
  const _YearPill({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final years = List<int>.generate(8, (i) => 2021 + i);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: DropdownButton<int>(
          value: value,
          underline: const SizedBox.shrink(),
          items: [
            for (final y in years) DropdownMenuItem(value: y, child: Text('$y'))
          ],
          onChanged: (v) => v == null ? null : onChanged(v),
        ),
      ),
    );
  }
}

class _MetricSegmented extends StatelessWidget {
  const _MetricSegmented({required this.value, required this.onChanged});
  final Metric value;
  final ValueChanged<Metric> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final m in Metric.values)
          _Segment(
            label: m.label,
            selected: value == m,
            onTap: () => onChanged(m),
          ),
      ]),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? c.withOpacity(.08) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? c : Colors.black87,
            )),
      ),
    );
  }
}

class _ModeIcon extends StatelessWidget {
  const _ModeIcon(
      {required this.active,
        required this.icon,
        required this.tooltip,
        required this.onTap});
  final bool active;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: active ? c : Colors.grey.shade300),
            borderRadius: BorderRadius.circular(8),
            color: active ? c.withOpacity(.08) : null,
          ),
          child: Icon(icon, size: 18, color: active ? c : Colors.black87),
        ),
      ),
    );
  }
}

// ----- Quarterly Sales list (card rows, no DataTable) -----
// ----- Quarterly Sales (card rows, no DataTable) -----
class _SalesTable extends StatelessWidget {
  const _SalesTable({required this.series});
  final List<MonthlyPoint> series;

// Keep the same column proportions for header and rows
  static const _flexIndex = 1;
  static const _flexPeriod = 3;
  static const _flexDetails = 2;
  static const _flexAmountPct = 3;
  static const _flexQtyPct = 3;
  static const _flexAmountUsd = 3;
  static const _flexQty = 2;

  @override
  Widget build(BuildContext context) {
    final headerStyle = GoogleFonts.inter(
      fontWeight: FontWeight.w800,
      color: Colors.grey[700],
      fontSize: 12.5,
      letterSpacing: .2,
    );

// Hide fully-empty months (same as before)
    final rows = series.where((m) =>
    (m.value != 0) || (m.qty != 0) || (m.amountPct != 0) || (m.qtyPct != 0)
    ).toList();

    Widget headerCell(String t, {int flex = 1, bool right = false}) {
      return Expanded(
        flex: flex,
        child: Align(
          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(t, style: headerStyle),
        ),
      );
    }

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
        child: Column(
          children: [
// Header bar (rounded, subtle)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  headerCell('#', flex: _flexIndex),
                  headerCell('PERIOD', flex: _flexPeriod),
                  headerCell('DETAILS', flex: _flexDetails),
                  headerCell('AMOUNT (%)', flex: _flexAmountPct, right: true),
                  headerCell('QTY (%)',    flex: _flexQtyPct,    right: true),
                  headerCell('AMOUNT (\$)',flex: _flexAmountUsd, right: true),
                  headerCell('QTY',        flex: _flexQty,       right: true),
                ],
              ),
            ),
            const SizedBox(height: 8),

// Rows → rounded cards with light shadow, deeper on hover
            for (int i = 0; i < rows.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: _MonthlyRowCard(
                  index: i + 1,
                  month: rows[i],
                  flexes: const (
                  _flexIndex, _flexPeriod, _flexDetails,
                  _flexAmountPct, _flexQtyPct, _flexAmountUsd, _flexQty
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MonthlyRowCard extends StatefulWidget {
  const _MonthlyRowCard({
    required this.index,
    required this.month,
    required this.flexes,
  });

  final int index;
  final MonthlyPoint month;
  final (int, int, int, int, int, int, int) flexes;

  @override
  State<_MonthlyRowCard> createState() => _MonthlyRowCardState();
}

class _MonthlyRowCardState extends State<_MonthlyRowCard> {
  bool _hover = false;

  Widget _num(String s) => Align(
    alignment: Alignment.centerRight,
    child: Text(
      s,
      style: GoogleFonts.inter(
        fontWeight: FontWeight.w700,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final (fIdx, fPer, fDet, fAmtPct, fQtyPct, fAmtUsd, fQty) = widget.flexes;
    final m = widget.month;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit:  (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              blurRadius: _hover ? 14 : 6,
              spreadRadius: 0,
              offset: const Offset(0, 2),
              color: Colors.black.withOpacity(_hover ? 0.10 : 0.06),
            ),
          ],
// Optional very soft border to match the mock
          border: Border.all(color: Colors.black.withOpacity(0.04)),
        ),
        child: Row(
          children: [
// # (bold)
            Expanded(
              flex: fIdx,
              child: Text(
                '${widget.index}',
                style: GoogleFonts.inter(fontWeight: FontWeight.w800),
              ),
            ),

// PERIOD
            Expanded(
              flex: fPer,
              child: Text(
                m.month,
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
            ),

// DETAILS (Quarter chip)
            Expanded(flex: fDet, child: Align(
              alignment: Alignment.centerLeft,
              child: _QuarterChip(q: m.quarter),
            )),

// AMOUNT (%) — right aligned
            Expanded(flex: fAmtPct, child: _num('${m.amountPct.toStringAsFixed(2)}%')),

// QTY (%) — right aligned
            Expanded(flex: fQtyPct, child: _num('${m.qtyPct.toStringAsFixed(2)}%')),

// AMOUNT ($) — right aligned, bold
            Expanded(flex: fAmtUsd, child: _num(_money(m.value))),

// QTY — right aligned
            Expanded(flex: fQty, child: _num('${m.qty}')),
          ],
        ),
      ),
    );
  }
}


class _HeaderCell extends StatelessWidget {
  const _HeaderCell(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.inter(
          fontWeight: FontWeight.w700, color: Colors.grey[700]),
    );
  }
}

class _QuarterChip extends StatelessWidget {
  const _QuarterChip({required this.q});
  final String q;
  @override
  Widget build(BuildContext context) {
    final bg = {
      'Q1': const Color(0xFFDBEAFE),
      'Q2': const Color(0xFFD1FAE5),
      'Q3': const Color(0xFFFDE68A),
      'Q4': const Color(0xFFFECACA),
    }[q] ??
        Colors.grey.shade200;

    final fg = {
      'Q1': const Color(0xFF2563EB),
      'Q2': const Color(0xFF059669),
      'Q3': const Color(0xFFD97706),
      'Q4': const Color(0xFFDC2626),
    }[q] ??
        Colors.black87;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration:
      BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child:
      Text(q, style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
    );
  }
}

// ----- Monthly chart + legend -----
class _MonthlyChartWithLegend extends StatelessWidget {
  const _MonthlyChartWithLegend({
    required this.series,
    required this.metric,
    required this.height,
  });
  final List<MonthlyPoint> series;
  final Metric metric;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: LayoutBuilder(builder: (_, c) {
          final h = math.max(220.0, c.maxWidth * 0.22); // scale with width
          return Column(
            children: [
              SizedBox(height: h, child: _InteractiveChart(series: series, metric: metric)),
              const SizedBox(height: 6),
              const _QuarterLegendRow(),
            ],
          );
        }),
      ),
    );

  }
}

class _QuarterLegendRow extends StatelessWidget {
  const _QuarterLegendRow();
  @override
  Widget build(BuildContext context) {
    const colors = {
      'Q1': Color(0xFF3B82F6),
      'Q2': Color(0xFF10B981),
      'Q3': Color(0xFFF59E0B),
      'Q4': Color(0xFFEF4444),
    };
    Widget item(String q) => Row(children: [
      Container(
        width: 10,
        height: 10,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
            color: colors[q], borderRadius: BorderRadius.circular(3)),
      ),
      Text(q, style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
    ]);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        item('Q1'),
        const SizedBox(width: 12),
        item('Q2'),
        const SizedBox(width: 12),
        item('Q3'),
        const SizedBox(width: 12),
        item('Q4')
      ],
    );
  }
}

class _InteractiveChart extends StatefulWidget {
  const _InteractiveChart({required this.series, required this.metric});
  final List<MonthlyPoint> series;
  final Metric metric;

  @override
  State<_InteractiveChart> createState() => _InteractiveChartState();
}

class _InteractiveChartState extends State<_InteractiveChart>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  int? _hoverIndex;

  double _yOf(MonthlyPoint p) => switch (widget.metric) {
    Metric.valueUSD => p.value,
    Metric.amountPct => p.amountPct,
    Metric.qtyPct => p.qtyPct,
    Metric.qty => p.qty.toDouble(),
  };

  Color _qColor(String q) => switch (q) {
    'Q1' => const Color(0xFF3B82F6),
    'Q2' => const Color(0xFF10B981),
    'Q3' => const Color(0xFFF59E0B),
    'Q4' => const Color(0xFFEF4444),
    _ => Colors.grey,
  };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bars = widget.series
        .map((p) =>
        _BarData(label: p.month, value: _yOf(p), color: _qColor(p.quarter)))
        .toList();

    final max =
    bars.fold<double>(0.0, (mx, b) => b.value > mx ? b.value : mx);
    final maxY = max == 0 ? 1.0 : max * 1.15;

    const double left = 54, right = 16, top = 18, bottom = 42;
    const double gap = 8, maxBarW = 22;

    return LayoutBuilder(
      builder: (context, constraints) {
        final chartW = constraints.maxWidth - left - right;
        final chartH = constraints.maxHeight - top - bottom;

        final count = bars.length;
        final raw = (chartW - gap * (count + 1)) / count;
        final double barW = raw.clamp(0.0, maxBarW).toDouble();
        final double usedW = gap * (count + 1) + barW * count;

        int? indexFromDx(double dx) {
          final localX = dx - left;
          if (localX < gap || localX > usedW - gap) return null;
          final i = ((localX - gap) / (barW + gap)).floor();
          if (i < 0 || i >= count) return null;
          final start = gap + i * (barW + gap);
          if (localX >= start && localX <= start + barW) return i;
          return null;
        }

        return TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 550),
          curve: Curves.easeOutCubic,
          tween: Tween(begin: 0, end: 1),
          builder: (context, t, _) {
            return MouseRegion(
              onHover: (e) {
                final rb = context.findRenderObject() as RenderBox?;
                if (rb == null) return;
                final pos = rb.globalToLocal(e.position);
                final idx = indexFromDx(pos.dx);
                if (idx != _hoverIndex) {
                  setState(() => _hoverIndex = idx);
                }
              },
              onExit: (_) => setState(() => _hoverIndex = null),
              child: Stack(
                children: [
                  CustomPaint(
                    painter: _BarPainterInteractive(
                      bars: bars,
                      maxY: maxY,
                      t: t,
                      leftPadding: left,
                      rightPadding: right,
                      topPadding: top,
                      bottomPadding: bottom,
                      showAsMoney: widget.metric == Metric.valueUSD,
                      hoveredIndex: _hoverIndex,
                      barWidth: barW,
                      gap: gap,
                      showValueLabels: true,
                    ),
                    child: const SizedBox.expand(),
                  ),
// AFTER
                  if (_hoverIndex != null)
                    _SmartBubble(
                      anchor: () {
                        final i = _hoverIndex!;
                        final leftX = left + gap + i * (barW + gap);
                        final barH = ((bars[i].value / maxY) * chartH) * t;
                        final x = leftX + barW / 2;
                        final y = (constraints.maxHeight - bottom) - barH - 6;
                        return Offset(x, y);
                      }(),
                      containerWidth: constraints.maxWidth,
                      title: '${widget.series[_hoverIndex!].month} — ${widget.series[_hoverIndex!].quarter}',
                      subtitle: widget.metric == Metric.valueUSD
                          ? _money(_yOf(widget.series[_hoverIndex!]))
                          : _yOf(widget.series[_hoverIndex!]).toStringAsFixed(0),
                    ),

                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _BarData {
  final String label;
  final double value;
  final Color color;
  _BarData({required this.label, required this.value, required this.color});
}

class _BarPainterInteractive extends CustomPainter {
  _BarPainterInteractive({
    required this.bars,
    required this.maxY,
    required this.t,
    required this.leftPadding,
    required this.rightPadding,
    required this.topPadding,
    required this.bottomPadding,
    required this.showAsMoney,
    required this.hoveredIndex,
    required this.barWidth,
    required this.gap,
    this.showValueLabels = false, // <-- already in your ctor callsites
  });

  final List<_BarData> bars;
  final double maxY;
  final double t;
  final double leftPadding, rightPadding, topPadding, bottomPadding;
  final bool showAsMoney;
  final int? hoveredIndex;
  final double barWidth, gap;
  final bool showValueLabels; // <-- fixes “initializer not defined” error
  @override
  void paint(Canvas canvas, Size size) {
    final chartW = size.width - leftPadding - rightPadding;
    final chartH = size.height - topPadding - bottomPadding;
    final origin = Offset(leftPadding, size.height - bottomPadding);

    final axis = Paint()
      ..color = const Color(0xFF9CA3AF)
      ..strokeWidth = 1;
    final grid = Paint()
      ..color = const Color(0xFFE5E7EB)
      ..strokeWidth = 1;

// axes
    canvas.drawLine(
        origin, Offset(size.width - rightPadding, origin.dy), axis);
    canvas.drawLine(origin, Offset(origin.dx, topPadding), axis);

// grid + labels
    final tp = TextPainter(textDirection: ui.TextDirection.ltr);
    for (int i = 0; i <= 4; i++) {
      final frac = i / 4.0;
      final y = origin.dy - chartH * frac;
      canvas.drawLine(Offset(origin.dx, y),
          Offset(size.width - rightPadding, y), grid);
      final v = maxY * frac;
      tp.text = TextSpan(
        text: showAsMoney ? _shortMoney(v) : v.toStringAsFixed(0),
        style: const TextStyle(fontSize: 10, color: Color(0xFF6B7280)),
      );
      tp.layout();
      tp.paint(
          canvas, Offset(origin.dx - 6 - tp.width, y - tp.height / 2));
    }

// hover column
    if (hoveredIndex != null) {
      final i = hoveredIndex!;
      final left = leftPadding + gap + i * (barWidth + gap);
      final rect = Rect.fromLTWH(left, topPadding, barWidth, chartH);
      canvas.drawRect(
          rect, Paint()..color = const Color(0xFF9CA3AF).withOpacity(.18));
    }

// bars + X labels
    for (int i = 0; i < bars.length; i++) {
      final b = bars[i];
      final left = leftPadding + gap + i * (barWidth + gap);
      final h = ((b.value / maxY) * chartH) * t;

      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, origin.dy - h, barWidth, h),
        const Radius.circular(4),
      );
      final color =
      i == hoveredIndex ? b.color.withOpacity(.85) : b.color;
      canvas.drawRRect(r, Paint()..color = color);

      final monthLabel = TextPainter(
        text: TextSpan(
            text: bars[i].label, style: const TextStyle(fontSize: 10.5)),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: barWidth + 14);
      monthLabel.paint(
        canvas,
        Offset(left + (barWidth - monthLabel.width) / 2, origin.dy + 4),
      );
    }
  }

  String _shortMoney(double v) {
    if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(2)}M';
    if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(0)}k';
    return v.toStringAsFixed(0);
  }

  @override
  bool shouldRepaint(covariant _BarPainterInteractive old) =>
      old.t != t ||
          old.maxY != maxY ||
          old.bars != bars ||
          old.hoveredIndex != hoveredIndex ||
          old.barWidth != barWidth ||
          old.gap != gap ||
          old.showAsMoney != showAsMoney;
}

// ------------- Tooltip bubble -------------
class _TooltipBubble extends StatelessWidget {
  const _TooltipBubble({
    required this.month,
    required this.quarter,
    required this.value,
    required this.color,
    required this.computePosition,
    required this.showAsMoney,
  });

  final String month;
  final String quarter;
  final double value;
  final Color color;
  final Offset Function() computePosition;
  final bool showAsMoney;

  String get _valueText =>
      showAsMoney ? _money(value) : value.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final pos = computePosition();
    return Positioned(
      left:
      (pos.dx - 64).clamp(0.0, MediaQuery.of(context).size.width - 128),
      top: (pos.dy - 42).clamp(0.0, double.infinity),
      child: Material(
        elevation: 2,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 128,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(month,
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Row(children: [
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                        color: color, borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('$quarter : $_valueText',
                      style: GoogleFonts.inter(
                          color: color, fontWeight: FontWeight.w600)),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}


// ===================== Top AMs – card rows (no DataTable) =====================
class _TopAmsTable extends StatelessWidget {
  const _TopAmsTable({required this.rows});
  final List<TopAmRanked> rows;

  @override
  Widget build(BuildContext context) {
    const rankW = 36.0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ListHeader(children: const [
              SizedBox(width: rankW, child: Text('#', textAlign: TextAlign.center)),
              Expanded(flex: 6, child: _HeaderCell('AM')),
              Expanded(flex: 3, child: _HeaderCell('QTY')),
              Expanded(flex: 4, child: _HeaderCell('AMOUNT')),
              Expanded(flex: 3, child: _HeaderCell('QTY %')),
              Expanded(flex: 3, child: _HeaderCell('AMOUNT %')),
            ]),
            const SizedBox(height: 8),
            for (int i = 0; i < rows.length; i++)
              _HoverRowCard(
                child: Row(
                  children: [
                    SizedBox(width: rankW, child: Center(child: _RankBadge(i + 1))),
                    Expanded(
                      flex: 6,
                      child: Tooltip(
                        message: _amLabelForUi(rows[i].amLabel),
                        waitDuration: const Duration(milliseconds: 350),
                        child: Text(
                          _amLabelForUi(rows[i].amLabel),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    Expanded(flex: 3, child: _numRight('${rows[i].totalQty}')),
                    Expanded(flex: 4, child: _numRight(_money(rows[i].totalFinalPrice))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].qtyPercentage))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].valuePercentage))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}


// Unified HBar version (image #2 look)
class _TopAmsChart extends StatelessWidget {
  const _TopAmsChart({required this.rows});
  final List<TopAmRanked> rows;

  @override
  Widget build(BuildContext context) {
    return _GenericHBarChart<TopAmRanked>(
      items: rows,
      label: (r) => _amLabelForUi(r.amLabel),
      valuePct: (r) => r.valuePercentage,
      subtitleFor: (r) =>
      'Amount % : ${r.valuePercentage.toStringAsFixed(2)}',
      variantKey: 'amount',
    );
  }
}


// ===================== Top Customers – compact table (no h-scroll) =====================

// ===================== Top Customers – card rows (no DataTable) =====================
class _TopCustomersTable extends StatelessWidget {
  const _TopCustomersTable({required this.rows});
  final List<TopCompanyRanked> rows;

  @override
  Widget build(BuildContext context) {
    const rankW = 36.0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ListHeader(children: const [
              SizedBox(width: rankW, child: Text('#', textAlign: TextAlign.center)),
              Expanded(flex: 7, child: _HeaderCell('CUSTOMER')),
              Expanded(flex: 3, child: _HeaderCell('QTY')),
              Expanded(flex: 4, child: _HeaderCell('AMOUNT')),
              Expanded(flex: 3, child: _HeaderCell('QTY %')),
              Expanded(flex: 3, child: _HeaderCell('AMOUNT %')),
            ]),
            const SizedBox(height: 8),
            for (int i = 0; i < rows.length; i++)
              _HoverRowCard(
                child: Row(
                  children: [
                    SizedBox(width: rankW, child: Center(child: _RankBadge(i + 1))),
                    Expanded(
                      flex: 7,
                      child: Tooltip(
                        message: rows[i].companyName,
                        waitDuration: const Duration(milliseconds: 350),
                        child: Text(
                          rows[i].companyName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    Expanded(flex: 3, child: _numRight('${rows[i].totalQty}')),
                    Expanded(flex: 4, child: _numRight(_money(rows[i].totalFinalPrice))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].qtyPercentage))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].valuePercentage))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}


// Unified HBar version (image #2 look)
class _TopCustomersChart extends StatelessWidget {
  const _TopCustomersChart({required this.rows});
  final List<TopCompanyRanked> rows;

  @override
  Widget build(BuildContext context) {
    return _GenericHBarChart<TopCompanyRanked>(
      items: rows,
      label: (r) => r.companyName,
      valuePct: (r) => r.valuePercentage,
      subtitleFor: (r) =>
      'Amount % : ${r.valuePercentage.toStringAsFixed(2)}',
      variantKey: 'amount',
    );
  }
}

List<TopCompanyRanked> _custCache = const [];
bool _custLoading = false;


// ===================== NEW — Top Categories widgets =====================

enum CatMode { table, hbar, vbar }

class TopCategoriesSection extends StatefulWidget {
  const TopCategoriesSection({super.key, required this.api});
  final AnalyticsApi api;

  @override
  State<TopCategoriesSection> createState() => _TopCategoriesSectionState();
}

class _TopCategoriesSectionState extends State<TopCategoriesSection> {
  DurationFilter _dur = DurationFilter.ytd;
  CatMode _mode = CatMode.hbar;

  late Future<List<TopCategoryRanked>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<TopCategoryRanked>> _load() {
    return widget.api.buildTopCategories(_dur.apiParam, year: null, limit: 12);
  }

  void _setDur(DurationFilter d) {
    setState(() {
      _dur = d;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      title: 'Top Categories',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RangePillsColorful(active: _dur, onChanged: _setDur),
          const SizedBox(width: 8),
          _CatModeToggle(
            mode: _mode,
            onMode: (m) => setState(() => _mode = m),
          ),
        ],
      ),
      child: FutureBuilder<List<TopCategoryRanked>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const _SalesTrackerSkeleton();
          }
          if (snap.hasError) {
            return _Error(
              message: '${snap.error}',
              onRetry: () => setState(() => _future = _load()),
            );
          }
          final rows = snap.data ?? const <TopCategoryRanked>[];
          if (rows.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: Text('No data available')),
            );
          }
          switch (_mode) {
            case CatMode.table:
              return _TopCategoriesTable(rows: rows);
            case CatMode.hbar:
              return _GenericHBarChart<TopCategoryRanked>(
                items: rows,
                label: (r) => r.categoryName,
                valuePct: (r) => r.valuePercentage,
                subtitleFor: (r) =>
                'valuePercentage : ${r.valuePercentage.toStringAsFixed(2)}',
              );
            case CatMode.vbar:
              return _GenericVBarChart< TopCategoryRanked >(
                height: 260,
                items: rows,
                label: (r) => r.categoryName,
                value: (r) => r.totalFinalPrice,
                showAsMoney: true,
                color: const Color(0xFF2563EB),
              );
          }
        },
      ),
    );
  }
}

class _DurationPills extends StatelessWidget {
  const _DurationPills({required this.active, required this.onChanged});
  final DurationFilter active;
  final ValueChanged<DurationFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final pills = DurationFilter.values;
    final c = Theme.of(context).colorScheme.primary;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in pills) ...[
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onChanged(p),
              child: Container(
                padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: p == active ? c.withOpacity(.08) : null,
                  border: Border.all(color: p == active ? c : Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  p.label,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: p == active ? c : Colors.black87,
                  ),
                ),
              ),
            ),
            if (p != pills.last) const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

class _CatModeToggle extends StatelessWidget {
  const _CatModeToggle({required this.mode, required this.onMode});
  final CatMode mode;
  final ValueChanged<CatMode> onMode;

  @override
  Widget build(BuildContext context) {
    final inactive = Colors.grey.shade600;
    final active = const Color(0xFF111827);

    Widget b(IconData icon, bool isActive, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 16, color: isActive ? active : inactive),
      ),
    );

    return Row(
      children: [
        b(Icons.grid_on_rounded, mode == CatMode.table,
                () => onMode(CatMode.table)),
        const SizedBox(width: 6),
        b(Icons.stacked_bar_chart_rounded, mode == CatMode.hbar,
                () => onMode(CatMode.hbar)),
        const SizedBox(width: 6),
        b(Icons.bar_chart_rounded, mode == CatMode.vbar,
                () => onMode(CatMode.vbar)),
      ],
    );
  }
}

// ===================== Top Categories – card rows (no DataTable) =====================
class _TopCategoriesTable extends StatelessWidget {
  const _TopCategoriesTable({required this.rows});
  final List<TopCategoryRanked> rows;

  @override
  Widget build(BuildContext context) {
    const rankW = 36.0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ListHeader(children: const [
              SizedBox(width: rankW, child: Text('#', textAlign: TextAlign.center)),
              Expanded(flex: 7, child: _HeaderCell('CATEGORY')),
              Expanded(flex: 3, child: _HeaderCell('QTY')),
              Expanded(flex: 4, child: _HeaderCell('AMOUNT')),
              Expanded(flex: 3, child: _HeaderCell('QTY %')),
              Expanded(flex: 3, child: _HeaderCell('AMOUNT %')),
            ]),
            const SizedBox(height: 8),
            for (int i = 0; i < rows.length; i++)
              _HoverRowCard(
                child: Row(
                  children: [
                    SizedBox(width: rankW, child: Center(child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700)))),

                    Expanded(
                      flex: 7,
                      child: Tooltip(
                        message: rows[i].categoryName,
                        waitDuration: const Duration(milliseconds: 350),
                        child: Text(
                          rows[i].categoryName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),

                    Expanded(flex: 3, child: _numRight('${rows[i].totalQty}')),
                    Expanded(flex: 4, child: _numRight(_money(rows[i].totalFinalPrice))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].qtyPercentage))),
                    Expanded(flex: 3, child: _numRight(_pct(rows[i].valuePercentage))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}




// ===================== Top Countries & Products (side by side) =====================

class TopCountriesProductsSection extends StatefulWidget {
  const TopCountriesProductsSection({super.key, required this.api});
  final AnalyticsApi api;

  @override
  State<TopCountriesProductsSection> createState() =>
      _TopCountriesProductsSectionState();
}

class _TopCountriesProductsSectionState
    extends State<TopCountriesProductsSection> {
// Countries card
  DurationFilter _countryDur = DurationFilter.ytd;
  bool _countryChart = true;

// Products card
  DurationFilter _productDur = DurationFilter.ytd;
  bool _productChart = true;


  late Future<List<TopCountryRanked>> _futureCountries;
  late Future<List<TopProductRanked>> _futureProducts;

  @override
  void initState() {
    super.initState();
    _futureCountries = _loadCountries();
    _futureProducts = _loadProducts();
  }

  Future<List<TopCountryRanked>> _loadCountries() {
    return widget.api.buildTopCountries(_countryDur.apiParam, year: null, limit: 12);
  }

  Future<List<TopProductRanked>> _loadProducts() {
    return widget.api.buildTopProducts(_productDur.apiParam, year: null, limit: 12);
  }

  void _setCountryDur(DurationFilter d) {
    setState(() {
      _countryDur = d;
      _futureCountries = _loadCountries();
    });
  }

  void _setProductDur(DurationFilter d) {
    setState(() {
      _productDur = d;
      _futureProducts = _loadProducts();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
// Left: Top Countries
        Expanded(
          child: _CardShell(
            title: 'Top Countries',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RangePillsColorful(active: _countryDur, onChanged: _setCountryDur),
                const SizedBox(width: 8),
                _ToggleIcons(
                  isChart: _countryChart,
                  onGrid: () => setState(() => _countryChart = false),
                  onChart: () => setState(() => _countryChart = true),
                ),
              ],
            ),
            child: FutureBuilder<List<TopCountryRanked>>(
              future: _futureCountries,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                    height: 260,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () => setState(() => _futureCountries = _loadCountries()),
                  );
                }
                final rows = snap.data ?? const <TopCountryRanked>[];
                return _countryChart
                    ? _GenericHBarChart<TopCountryRanked>(
                  items: rows,
                  label: (r) => r.countryName,
                  valuePct: (r) => r.valuePercentage,
                  subtitleFor: (r) =>
                  'valuePercentage : ${r.valuePercentage.toStringAsFixed(2)}',
                )
                    : _GenericRankedTable<TopCountryRanked>(
                  rows: rows,
                  labelTitle: 'COUNTRY',
                  label: (r) => r.countryName,
                  qty: (r) => r.totalQty,
                  amount: (r) => r.totalFinalPrice,
                  qtyPct: (r) => r.qtyPercentage,
                  amountPct: (r) => r.valuePercentage,
                );
              },
            ),
          ),
        ),

        const SizedBox(width: 12),

// Right: Top Products
        Expanded(
          child: _CardShell(
            title: 'Top Products',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RangePillsColorful(active: _productDur, onChanged: _setProductDur),
                const SizedBox(width: 8),
                _ToggleIcons(
                  isChart: _productChart,
                  onGrid: () => setState(() => _productChart = false),
                  onChart: () => setState(() => _productChart = true),
                ),
              ],
            ),
            child: FutureBuilder<List<TopProductRanked>>(
              future: _futureProducts,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
                }
                if (snap.hasError) {
                  return _Error(
                    message: '${snap.error}',
                    onRetry: () => setState(() => _futureProducts = _loadProducts()),
                  );
                }
                final rows = snap.data ?? const <TopProductRanked>[];
                return _productChart
                    ? _GenericHBarChart<TopProductRanked>(
                  items: rows,
                  label: (r) => r.productName,
                  valuePct: (r) => r.valuePercentage,
                  subtitleFor: (r) =>
                  'valuePercentage : ${r.valuePercentage.toStringAsFixed(2)}',
                )
                    : _GenericRankedTable<TopProductRanked>(
                  rows: rows,
                  labelTitle: 'PRODUCT',
                  label: (r) => r.productName,
                  qty: (r) => r.totalQty,
                  amount: (r) => r.totalFinalPrice,
                  qtyPct: (r) => r.qtyPercentage,
                  amountPct: (r) => r.valuePercentage,
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
// ───────────────────────────── Pie chart for Top Categories (HOVER) ───────────
class _TopCategoriesPie extends StatefulWidget {
  const _TopCategoriesPie({required this.rows, this.height = 360});
  final List<TopCategoryRanked> rows;
  final double height;

  @override
  State<_TopCategoriesPie> createState() => _TopCategoriesPieState();
}

class _TopCategoriesPieState extends State<_TopCategoriesPie>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  int? _hover;     // hovered slice index
  Offset? _anchor; // bubble anchor point inside the slice

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final rows  = widget.rows;
    final total = rows.fold<double>(0.0, (s, r) => s + r.totalFinalPrice);
    if (total <= 0) {
      return SizedBox(
        height: widget.height,
        child: const Center(child: Text('No data')),
      );
    }

// palette
    final palette = <Color>[
      const Color(0xFF3B82F6), const Color(0xFFF59E0B), const Color(0xFF10B981),
      const Color(0xFFEF4444), const Color(0xFF8B5CF6), const Color(0xFFEAB308),
      const Color(0xFF06B6D4), const Color(0xFFFB7185), const Color(0xFF22C55E),
      const Color(0xFF6366F1), const Color(0xFF14B8A6), const Color(0xFF60A5FA),
    ];

// Build slice metadata
    final slices = <({double start, double sweep, String label, Color color, double value})>[];
    double start = -math.pi / 2; // 12 o'clock
    for (int i = 0; i < rows.length; i++) {
      final v = rows[i].totalFinalPrice;
      final sweep = (v / total) * 2 * math.pi;
      slices.add((
      start: start,
      sweep: sweep,
      label: rows[i].categoryName,
      color: palette[i % palette.length],
      value: v,
      ));
      start += sweep;
    }

    return Column(
      children: [
        SizedBox(
          height: widget.height - 60,
          child: LayoutBuilder(
            builder: (context, c) {
              final boxH   = c.maxHeight;
              final boxW   = c.maxWidth;
              final r      = math.min(boxW, boxH) * .42;
              final center = Offset(boxW / 2, boxH / 2);

              int? _hitTest(Offset local) {
                final dx = local.dx - center.dx, dy = local.dy - center.dy;
                final dist = math.sqrt(dx * dx + dy * dy);
                if (dist > r) return null; // outside
                var ang = math.atan2(dy, dx); // [-π, π]
                if (ang < -math.pi / 2) ang += 2 * math.pi; // align to start
                for (int i = 0; i < slices.length; i++) {
                  final s = slices[i];
                  var a0 = s.start, a1 = s.start + s.sweep;
                  if (ang < a0) ang += 2 * math.pi;
                  if (ang >= a0 && ang <= a1) return i;
                }
                return null;
              }

              Offset _centroidOf(int i) {
                final s   = slices[i];
                final mid = s.start + s.sweep / 2;
                return Offset(
                  center.dx + r * 0.70 * math.cos(mid),
                  center.dy + r * 0.70 * math.sin(mid),
                );
              }

              return TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutCubic,
                tween: Tween(begin: 0.0, end: 1.0),
                builder: (context, t, _) {
                  return MouseRegion(
                    onHover: (e) {
                      final rb = context.findRenderObject() as RenderBox?;
                      if (rb == null) return;
                      final local = rb.globalToLocal(e.position);
                      final idx = _hitTest(local);
                      if (idx != _hover) {
                        setState(() {
                          _hover  = idx;
                          _anchor = (idx == null) ? null : _centroidOf(idx);
                        });
                      }
                    },
                    onExit: (_) => setState(() { _hover = null; _anchor = null; }),
                    child: Stack(
                      children: [
                        CustomPaint(
                          painter: _PiePainter(
                            slices: slices,
                            hoveredIndex: _hover,
                            t: t, // <-- provided by TweenAnimationBuilder
                          ),
                          child: const SizedBox.expand(),
                        ),
                        if (_hover != null && _anchor != null)
                          _SmartBubble(
                            anchor: _anchor!,
                            containerWidth: c.maxWidth,
                            title: slices[_hover!].label,
                            subtitle: _money(slices[_hover!].value),
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        const SizedBox(height: 8),
// Legend
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 14,
          runSpacing: 10,
          children: [
            for (int i = 0; i < slices.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10, height: 10,
                    decoration: BoxDecoration(
                      color: slices[i].color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    slices[i].label,
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _PiePainter extends CustomPainter {
  _PiePainter({
    required this.slices,
    required this.hoveredIndex,
    required this.t,
  });

  final List<({double start, double sweep, String label, Color color, double value})> slices;
  final int? hoveredIndex;
  final double t; // 0..1

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) * .42;
    final c = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: c, radius: r);

    for (int i = 0; i < slices.length; i++) {
      final s = slices[i];
      final paint = Paint()
        ..color = i == hoveredIndex ? s.color.withOpacity(.9) : s.color;
      canvas.drawArc(rect, s.start, s.sweep * t, true, paint);
    }

    if (hoveredIndex != null) {
      final s = slices[hoveredIndex!];
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white.withOpacity(.9);
      canvas.drawArc(rect, s.start, s.sweep * t, true, ring);
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter old) =>
      old.slices != slices || old.hoveredIndex != hoveredIndex || old.t != t;
}

class _FancyDonutLoader extends StatefulWidget {
  const _FancyDonutLoader();
  @override
  State<_FancyDonutLoader> createState() => _FancyDonutLoaderState();
}

class _FancyDonutLoaderState extends State<_FancyDonutLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat();
  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        painter: _DonutLoaderPainter(angle: _c.value * 2 * math.pi),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DonutLoaderPainter extends CustomPainter {
  _DonutLoaderPainter({required this.angle});
  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) * .32;
    final c = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: c, radius: r);

// Track
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18
      ..color = const Color(0xFFE5E7EB);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);

// Three sweeping arcs for the "wow" feel
    final colors = [
      const Color(0xFF6366F1),
      const Color(0xFF10B981),
      const Color(0xFFF59E0B),
    ];
    for (int i = 0; i < 3; i++) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 18
        ..color = colors[i].withOpacity(.90);
      final start = angle + i * (2 * math.pi / 3);
      canvas.drawArc(rect, start, math.pi * .55, false, p);

// spark at the tip
      final tip = Offset(
        c.dx + r * math.cos(start + math.pi * .55),
        c.dy + r * math.sin(start + math.pi * .55),
      );
      canvas.drawCircle(tip, 3.2, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutLoaderPainter old) => old.angle != angle;
}
class _GlassUpdateShimmer extends StatefulWidget {
  const _GlassUpdateShimmer();
  @override
  State<_GlassUpdateShimmer> createState() => _GlassUpdateShimmerState();
}

class _GlassUpdateShimmerState extends State<_GlassUpdateShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat();
  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => CustomPaint(
          painter: _CurtainPainter(t: _c.value),
        ),
      ),
    );
  }
}

class _CurtainPainter extends CustomPainter {
  _CurtainPainter({required this.t});
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
// Diagonal band sweeping across
    final w = size.width, h = size.height;
    final bandW = w * .45;
    final x = (t * (w + bandW)) - bandW;

    final rect = Rect.fromLTWH(x, 0, bandW, h);
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment(-1, -1), end: Alignment(1, 1),
        colors: [Colors.transparent, Color(0x66FFFFFF), Colors.transparent],
        stops: [0.0, 0.5, 1.0],
      ).createShader(rect);

// soft glass background
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h),
        Paint()..color = Colors.white.withOpacity(.05));

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(12)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _CurtainPainter old) => old.t != t;
}

// ───────────────────── Improved Shockwave FX (softer + multi-ripple) ─────────────────────
class _ShockwaveFX extends StatefulWidget {
  const _ShockwaveFX({super.key});
  @override
  State<_ShockwaveFX> createState() => _ShockwaveFXState();
}

class _ShockwaveFXState extends State<_ShockwaveFX>
    with SingleTickerProviderStateMixin {
  // A bit longer but still snappy
  late final AnimationController _c =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 820));

  Offset _origin = Offset.zero;
  Color _color = const Color(0xFF2563EB);

  // Call this from anywhere you keep a GlobalKey to this widget
  void boom({required Offset at, Color? color}) {
    _origin = at;
    _color = color ?? _color;
    _c
      ..stop()
      ..reset()
      ..forward();
    setState(() {}); // paint immediately
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_c.isAnimating) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        return CustomPaint(
          painter: _ShockwavePainter(
            origin: _origin,
            t: _c.value,
            color: _color,
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

class _ShockwavePainter extends CustomPainter {
  _ShockwavePainter({required this.origin, required this.t, required this.color});
  final Offset origin;
  final double t;       // 0..1
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final maxR = (size.width + size.height) * 0.6;
    final r = ui.lerpDouble(0, maxR, Curves.easeOut.transform(t))!;
    final fade = (1 - t).clamp(0.0, 1.0);

    // Expanding ring
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ui.lerpDouble(22, 2, t)!
      ..color = color.withOpacity(0.25 * fade);
    canvas.drawCircle(origin, r, ring);

    // Soft inner pulse
    final fill = Paint()..color = color.withOpacity(0.06 * fade);
    canvas.drawCircle(origin, r * 0.55, fill);
  }

  @override
  bool shouldRepaint(covariant _ShockwavePainter old) =>
      old.t != t || old.origin != origin || old.color != color;
}


// ===================== Generic charts & tables (reuse across sections) =====================

// helper to avoid importing foundation.dart just for listEquals
bool _listEqualsD(List<double> a, List<double> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ===================== Horizontal Bar Chart (names on Y axis, animated) =====================
// Drop-in that matches your current calls (no required height argument).
// - Names render in a left label column (Y axis).
// - X axis is % with nice ticks (uses your _niceAxis).
// - Hover shows your existing _SmartBubble.
// - Animates on first paint and when variantKey/data changes.
// - If parent gives no height, it picks a sensible self height (so you don't need to wrap it).

// --- in _GenericHBarChart<T> (constructor + fields): add trailing labels options
class _GenericHBarChart<T> extends StatefulWidget {
  const _GenericHBarChart({
    super.key,
    required this.items,
    required this.label,
    required this.valuePct,
    required this.subtitleFor,
    this.variantKey,
    this.preferredHeight,
    this.showTrailingNames = true,          // NEW (default ON)
    this.trailingGap = 8,                   // NEW
    this.trailingMaxWidthFraction = 0.36,   // NEW (max width for right labels)
  });

  final List<T> items;
  final String Function(T) label;
  final double Function(T) valuePct;
  final String Function(T) subtitleFor;
  final String? variantKey;
  final double? preferredHeight;

  // NEW
  final bool showTrailingNames;
  final double trailingGap;
  final double trailingMaxWidthFraction;

  @override
  State<_GenericHBarChart<T>> createState() => _GenericHBarChartState<T>();
}


class _GenericHBarChartState<T> extends State<_GenericHBarChart<T>> {
  int? _hoverIndex;

  // Measure a subset of labels to decide the left column width.
  double _measureLabelColWidth(BoxConstraints c, TextStyle style) {
    if (widget.items.isEmpty) return 80;
    final tp = TextPainter(textDirection: ui.TextDirection.ltr, maxLines: 1, ellipsis: '…');
    double maxW = 0;
    final limit = math.min(22, widget.items.length); // cheap sample
    for (int i = 0; i < limit; i++) {
      tp.text = TextSpan(text: widget.label(widget.items[i]), style: style);
      tp.layout(maxWidth: c.maxWidth * .6);
      maxW = math.max(maxW, tp.width);
    }
    return maxW.clamp(80, math.min(240.0, c.maxWidth * .40));
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final n = items.length;

    // Padding around the drawing area.
    const double top = 12, bottom = 30, right = 14; // bottom leaves room for X ticks

    // Preferred geometry (will shrink to fit as needed)
    const double prefBarH = 20, minBarH = 12, prefGap = 8, minGap = 3;

    // Axis: percent; allow > 100
    final dataMax = items.isEmpty
        ? 1.0
        : items.map(widget.valuePct).fold<double>(0.0, (mx, v) => v > mx ? v : mx);
    final axis = _niceAxis(dataMax <= 0 ? 1 : dataMax, targetTicks: 4);

    // Resolve height:
    // - If parent is unbounded, we compute our own.
    // - If parent bounds us, we fit all bars by squeezing bar height/gap (no vertical scroll).
    Widget buildChart(double resolvedHeight) {
      return SizedBox(
        height: resolvedHeight,
        child: LayoutBuilder(builder: (context, c) {
          final labelStyle = GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 12.5);
          // Compute label column width (left side).
          final labelColW = _measureLabelColWidth(c, labelStyle);
          final left = 10 + labelColW + 10; // gutter + label + gap

          // Compute bar height & gap so all bars fit.
          final availH = (c.maxHeight - top - bottom).clamp(0.0, double.infinity);
          double barH = prefBarH;
          double gap = prefGap;

          double needed = n * barH + (n - 1) * gap;
          if (needed > availH) {
            gap = minGap;
            needed = n * barH + (n - 1) * gap;
          }
          if (needed > availH) {
            barH = minBarH;
            needed = n * barH + (n - 1) * gap;
          }
          if (needed > availH && n > 0) {
            // Force exact fit with minimum gap, distribute to bars.
            gap = minGap;
            barH = ((availH - (n - 1) * gap) / n).clamp(4.0, minBarH);
          }

          // Mouse hit-testing: map local dy -> row index.
          int? indexFromDy(double dy) {
            final y = dy - top;
            if (y < 0 || y > availH) return null;
            final row = (y / (barH + gap)).floor();
            if (row < 0 || row >= n) return null;
            final y0 = row * (barH + gap);
            return (y >= y0 && y <= y0 + barH) ? row : null;
          }

          // Animation key includes variant + count + axis so we morph nicely on mode changes.
          final animKey = ValueKey('${widget.variantKey ?? 'hbar'}:$n:${axis.max.toStringAsFixed(2)}');

          return TweenAnimationBuilder<double>(
            key: animKey,
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 520),
            curve: Curves.easeOutCubic,
            builder: (context, t, _) {
              return MouseRegion(
                onHover: (e) {
                  final rb = context.findRenderObject() as RenderBox?;
                  if (rb == null) return;
                  final p = rb.globalToLocal(e.position);
                  final idx = indexFromDy(p.dy);
                  if (idx != _hoverIndex) setState(() => _hoverIndex = idx);
                },
                onExit: (_) => setState(() => _hoverIndex = null),
                child: Stack(
                  children: [
                    // Bars + axes
                    // --- when building the painter: pass the new options
                    CustomPaint(
                      painter: _HBarPainter<T>(
                        items: items,
                        label: widget.label,
                        valuePct: widget.valuePct,
                        labelStyle: labelStyle,
                        labelColW: labelColW,
                        t: t,
                        left: left,
                        right: right,
                        top: top,
                        bottom: bottom,
                        barH: barH,
                        gap: gap,
                        axisMax: axis.max,
                        axisCount: axis.count,
                        hoveredIndex: _hoverIndex,
                        // NEW
                        showTrailingNames: widget.showTrailingNames,
                        trailingGap: widget.trailingGap,
                        trailingMaxWidthFraction: widget.trailingMaxWidthFraction,
                      ),
                      child: const SizedBox.expand(),
                    ),


                    // Tooltip bubble (re-uses your _SmartBubble and stays inside)
                    if (_hoverIndex != null && _hoverIndex! >= 0 && _hoverIndex! < n)
                      LayoutBuilder(builder: (_, dims) {
                        final chartW = dims.maxWidth;
                        final barAreaLeft = left;
                        final barAreaRight = dims.maxWidth - right;
                        final usableW = (barAreaRight - barAreaLeft).clamp(1.0, double.infinity);

                        final i = _hoverIndex!;
                        final v = widget.valuePct(items[i]);
                        final frac = (axis.max <= 0) ? 0.0 : (v / axis.max).clamp(0.0, 1.0);
                        final barLen = usableW * frac * t;

                        final y0 = top + i * (barH + gap) + barH / 2;
                        final x0 = barAreaLeft + barLen;

                        return _SmartBubble(
                          anchor: Offset(x0, y0),
                          containerWidth: chartW,
                          title: widget.label(items[i]),
                          subtitle: widget.subtitleFor(items[i]),
                        );
                      }),
                  ],
                ),
              );
            },
          );
        }),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      // If parent gives us a finite height, use it and squeeze bars to fit.
      if (constraints.hasBoundedHeight && constraints.maxHeight.isFinite) {
        return buildChart(constraints.maxHeight);
      }
      // Otherwise compute a nice self height (no caller changes needed).
      final target = widget.preferredHeight ?? 260.0;
      // For short/long lists, adapt between 220..420
      final natural = (top + bottom) +
          (n * prefBarH) + ((n > 0 ? n - 1 : 0) * prefGap);
      final resolved = natural.clamp(220.0, 420.0).toDouble();
      // Blend toward preferred height for stability
      final h = n == 0 ? target : ui.lerpDouble(resolved, target, 0.25)!;
      return buildChart(h);
    });
  }
}

// --- painter: add fields + draw the name to the right of each bar
class _HBarPainter<T> extends CustomPainter {
  _HBarPainter({
    required this.items,
    required this.label,
    required this.valuePct,
    required this.labelStyle,
    required this.labelColW,
    required this.t,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.barH,
    required this.gap,
    required this.axisMax,
    required this.axisCount,
    required this.hoveredIndex,
    // NEW
    required this.showTrailingNames,
    required this.trailingGap,
    required this.trailingMaxWidthFraction,
  });

  final List<T> items;
  final String Function(T) label;
  final double Function(T) valuePct;
  final TextStyle labelStyle;

  final double labelColW;
  final double t;
  final double left, right, top, bottom;
  final double barH, gap;

  final double axisMax;
  final int axisCount;
  final int? hoveredIndex;

  // NEW
  final bool showTrailingNames;
  final double trailingGap;
  final double trailingMaxWidthFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(left, size.height - bottom);
    final chartW = size.width - left - right;
    final chartH = size.height - top - bottom;

    final axisPaint = Paint()..color = const Color(0xFF9CA3AF)..strokeWidth = 1;
    final gridPaint = Paint()..color = const Color(0xFFE5E7EB)..strokeWidth = 1;

    // axes
    canvas.drawLine(origin, Offset(size.width - right, origin.dy), axisPaint);
    canvas.drawLine(origin, Offset(origin.dx, top), axisPaint);

    // x grid + tick labels
    final tp = TextPainter(textDirection: ui.TextDirection.ltr);
    for (int i = 0; i <= axisCount; i++) {
      final x = origin.dx + (chartW * (i / axisCount));
      canvas.drawLine(Offset(x, top), Offset(x, origin.dy), gridPaint);
      final val = axisMax * (i / axisCount);
      tp.text = const TextSpan(
        text: '', // set below per-iteration
      );
      tp.text = TextSpan(
        text: '${val.toStringAsFixed(0)}%',
        style: const TextStyle(fontSize: 10, color: Color(0xFF6B7280)),
      );
      tp.layout();
      tp.paint(canvas, Offset(x - tp.width / 2, origin.dy + 4));
    }

    // rows
    for (int i = 0; i < items.length; i++) {
      final rowTop = top + i * (barH + gap);
      final rowCenter = rowTop + barH / 2;

      // left-side name (y-axis)
      final name = label(items[i]);
      final lp = TextPainter(
        text: TextSpan(text: name, style: labelStyle),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: labelColW);
      lp.paint(canvas, Offset(left - 10 - lp.width, rowCenter - lp.height / 2));

      // bar
      final v = valuePct(items[i]);
      final frac = (axisMax <= 0) ? 0.0 : (v / axisMax).clamp(0.0, 1.0);
      final w = chartW * frac * t;

      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, rowTop, w, barH),
        const Radius.circular(6),
      );

      final hovered = (i == hoveredIndex);
      if (hovered) {
        final bg = Rect.fromLTWH(origin.dx, rowTop, chartW, barH);
        canvas.drawRect(bg, Paint()..color = const Color(0xFF9CA3AF).withOpacity(.14));
      }

      final color = (hovered ? const Color(0xFF2563EB) : const Color(0xFF3B82F6))
          .withOpacity(hovered ? 0.95 : 0.85);
      canvas.drawRRect(r, Paint()..color = color);

      // NEW: trailing name to the right of the bar (outside the Y axis)
      if (showTrailingNames && name.isNotEmpty) {
        final maxTrailW = (size.width - right) * trailingMaxWidthFraction;
        final trailTP = TextPainter(
          text: TextSpan(
            text: name,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF111827),
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: maxTrailW);

        // start right after the bar; clamp to the right edge so it never overflows
        double tx = origin.dx + w + trailingGap;
        final rightBound = size.width - right;
        if (tx + trailTP.width > rightBound) {
          tx = rightBound - trailTP.width;
        }
        final ty = rowCenter - trailTP.height / 2;
        trailTP.paint(canvas, Offset(tx, ty));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HBarPainter old) {
    return old.items != items ||
        old.t != t ||
        old.hoveredIndex != hoveredIndex ||
        old.labelColW != labelColW ||
        old.axisMax != axisMax ||
        old.barH != barH ||
        old.gap != gap ||
        old.left != left ||
        old.right != right ||
        old.top != top ||
        old.bottom != bottom ||
        // NEW
        old.showTrailingNames != showTrailingNames ||
        old.trailingGap != trailingGap ||
        old.trailingMaxWidthFraction != trailingMaxWidthFraction;
  }
}





// -------------------- VERTICAL BAR CHART (unchanged) --------------------

class _GenericVBarChart<T> extends StatefulWidget {
  const _GenericVBarChart({
    required this.items,
    required this.label,
    required this.value,
    required this.height,
    this.showAsMoney = false,
    this.color,
  });

  final List<T> items;
  final String Function(T) label;
  final double Function(T) value;
  final double height;
  final bool showAsMoney;
  final Color? color;

  @override
  State<_GenericVBarChart<T>> createState() => _GenericVBarChartState<T>();
}

class _GenericVBarChartState<T> extends State<_GenericVBarChart<T>>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  int? _hover;

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final bars = widget.items
        .map((e) => (label: widget.label(e), v: widget.value(e)))
        .toList();

    final max = bars.fold<double>(0.0, (m, b) => b.v > m ? b.v : m);
    final maxY = max == 0 ? 1.0 : max * 1.15;

    const double left = 54, right = 16, top = 18, bottom = 46;
    const double gap = 8, maxBarW = 26;
    final Color color = widget.color ?? const Color(0xFF2563EB);

    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(builder: (context, constraints) {
        final chartW = constraints.maxWidth - left - right;
        final chartH = constraints.maxHeight - top - bottom;

        final count = bars.length;
        final raw = (chartW - gap * (count + 1)) / (count == 0 ? 1 : count);
        final double barW = raw.clamp(0.0, maxBarW).toDouble();
        final double usedW = gap * (count + 1) + barW * count;

        int? indexFromDx(double dx) {
          final localX = dx - left;
          if (localX < gap || localX > usedW - gap) return null;
          final i = ((localX - gap) / (barW + gap)).floor();
          if (i < 0 || i >= count) return null;
          final start = gap + i * (barW + gap);
          if (localX >= start && localX <= start + barW) return i;
          return null;
        }

        return TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOutCubic,
          tween: Tween(begin: 0.0, end: 1.0),
          builder: (_, t, __) {
            return MouseRegion(
              onHover: (e) {
                final rb = context.findRenderObject() as RenderBox?;
                if (rb == null) return;
                final pos = rb.globalToLocal(e.position);
                final idx = indexFromDx(pos.dx);
                if (idx != _hover) setState(() => _hover = idx);
              },
              onExit: (_) => setState(() => _hover = null),
              child: Stack(
                children: [
                  CustomPaint(
                    painter: _GenericVBarPainter(
                      bars: bars,
                      t: t,
                      left: left,
                      right: right,
                      top: top,
                      bottom: bottom,
                      maxY: maxY,
                      barW: barW,
                      gap: gap,
                      color: color,
                      showAsMoney: widget.showAsMoney,
                      hovered: _hover,
                    ),
                    child: const SizedBox.expand(),
                  ),
                  if (_hover != null)
                    _SmartBubble(
                      anchor: () {
                        final i = _hover!;
                        final leftX = left + gap + i * (barW + gap);
                        final barH = ((bars[i].v / maxY) * chartH) * t;
                        final x = leftX + barW / 2;
                        final y = (constraints.maxHeight - bottom) - barH - 6;
                        return Offset(x, y);
                      }(),
                      containerWidth: constraints.maxWidth,
                      title: bars[_hover!].label,
                      subtitle: widget.showAsMoney
                          ? _money(bars[_hover!].v)
                          : bars[_hover!].v.toStringAsFixed(0),
                    ),
                ],
              ),
            );
          },
        );
      }),
    );
  }
}


class _GenericVBarPainter extends CustomPainter {
  _GenericVBarPainter({
    required this.bars,
    required this.t,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.maxY,
    required this.barW,
    required this.gap,
    required this.color,
    required this.showAsMoney,
    required this.hovered,
  });

  final List<({String label, double v})> bars;
  final double t;
  final double left, right, top, bottom, maxY, barW, gap;
  final Color color;
  final bool showAsMoney;
  final int? hovered;

  @override
  void paint(Canvas canvas, Size size) {
    final chartW = size.width - left - right;
    final chartH = size.height - top - bottom;
    final origin = Offset(left, size.height - bottom);

    final axis = Paint()
      ..color = const Color(0xFF9CA3AF)
      ..strokeWidth = 1;
    final grid = Paint()
      ..color = const Color(0xFFE5E7EB)
      ..strokeWidth = 1;

// axes
    canvas.drawLine(origin, Offset(size.width - right, origin.dy), axis);
    canvas.drawLine(origin, Offset(origin.dx, top), axis);

// grid + labels
    final tp = TextPainter(textDirection: ui.TextDirection.ltr);
    for (int i = 0; i <= 4; i++) {
      final frac = i / 4.0;
      final y = origin.dy - chartH * frac;
      canvas.drawLine(
          Offset(origin.dx, y), Offset(size.width - right, y), grid);
      final v = maxY * frac;
      tp.text = TextSpan(
        text: showAsMoney ? _shortMoney(v) : v.toStringAsFixed(0),
        style: const TextStyle(fontSize: 10, color: Color(0xFF6B7280)),
      );
      tp.layout();
      tp.paint(canvas, Offset(origin.dx - 6 - tp.width, y - tp.height / 2));
    }

// bars + labels
    for (int i = 0; i < bars.length; i++) {
      final leftX = left + gap + i * (barW + gap);
      final h = ((bars[i].v / maxY) * chartH) * t;

      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(leftX, origin.dy - h, barW, h),
        const Radius.circular(4),
      );
      final c = i == hovered ? color.withOpacity(.85) : color;
      canvas.drawRRect(r, Paint()..color = c);

      final monthLabel = TextPainter(
        text: TextSpan(text: bars[i].label, style: const TextStyle(fontSize: 10)),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: barW + 24);
      monthLabel.paint(
        canvas,
        Offset(leftX + (barW - monthLabel.width) / 2, origin.dy + 4),
      );
    }
  }

  String _shortMoney(double v) {
    if (v >= 1e9) return '${(v / 1e9).toStringAsFixed(2)}B';
    if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(2)}M';
    if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(0)}k';
    return v.toStringAsFixed(0);
  }

  @override
  bool shouldRepaint(covariant _GenericVBarPainter old) =>
      old.t != t ||
          old.maxY != maxY ||
          old.bars != bars ||
          old.hovered != hovered ||
          old.barW != barW ||
          old.gap != gap ||
          old.color != color ||
          old.showAsMoney != showAsMoney;
}

// -------------------- RANKED TABLE (unchanged) --------------------

// ───────────── NEW: Card-style generic ranked list (no DataTable) ─────────────
// ───────────── Card-style generic ranked list (no DataTable) ─────────────
class _GenericRankedTable<T> extends StatelessWidget {
  const _GenericRankedTable({
    super.key,
    required this.rows,
    required this.labelTitle,
    required this.label,
    required this.qty,
    required this.amount,
    required this.qtyPct,
    required this.amountPct,
  });

  final List<T> rows;
  final String labelTitle;
  final String Function(T) label;
  final num Function(T) qty;
  final num Function(T) amount;
  final num Function(T) qtyPct;
  final num Function(T) amountPct;

  @override
  Widget build(BuildContext context) {
    final headerStyle = GoogleFonts.inter(
      fontWeight: FontWeight.w800,
      color: Colors.grey[700],
    );

    Widget header() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12), // single rounded strip
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('#', style: headerStyle),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(flex: 6, child: Text(labelTitle, style: headerStyle)),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('QTY', style: headerStyle),
            ),
          ),
          Expanded(
            flex: 4,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('AMOUNT', style: headerStyle),
            ),
          ),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('QTY %', style: headerStyle),
            ),
          ),
          Expanded(
            flex: 4,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('AMOUNT %', style: headerStyle),
            ),
          ),
        ],
      ),
    );

    Widget rowCard(int i, T r) => _HoverRowCard(
// rounded card with soft shadow; hover deepens (handled by _HoverRowCard)
      child: Row(
        children: [
          SizedBox(width: 26, child: Center(child: _RankBadge(i + 1))),
          const SizedBox(width: 10),
// label
          Expanded(
            flex: 6,
            child: Text(
              label(r),
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
          ),
// qty
          Expanded(flex: 3, child: _numCellTight('${qty(r)}')),
// amount ($)
          Expanded(
            flex: 4,
            child: _numCellTight(_money(amount(r).toDouble())),
          ),
// qty %
          Expanded(
            flex: 3,
            child: _numCellTight('${qtyPct(r).toStringAsFixed(2)}%'),
          ),
// amount %
          Expanded(
            flex: 4,
            child: _numCellTight('${amountPct(r).toStringAsFixed(2)}%'),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header(),
        const SizedBox(height: 8),
        for (int i = 0; i < rows.length; i++) ...[
          rowCard(i, rows[i]),
          if (i != rows.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }
}


// ===================== HBAR (auto-fit, no vertical scroll) =====================

class _HBarFitPainter<T> extends CustomPainter {
  _HBarFitPainter({
    required this.items,
    required this.label,
    required this.valuePct,
  });

  final List<T> items;
  final String Function(T) label;
  final double Function(T) valuePct;

  static const double _leftPad = 12;
  static const double _rightPad = 12;
  static const double _topPad = 10;
  static const double _bottomPad = 18;
  static const double _gapY = 6;
  static const double _minBarH = 10;    // will compress down to this, but never smaller
  static const double _barRadius = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Measure label column width from longest label (capped at 45% width)
    final tp = TextPainter(textDirection: ui.TextDirection.ltr);
    double labelW = 0;
    for (final it in items) {
      tp.text = TextSpan(
        text: label(it),
        style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontSize: 12.5),
      );
      tp.layout(maxWidth: w * .60);
      labelW = math.max(labelW, tp.width);
    }
    labelW = labelW.clamp(60, w * .45);

    // Axis & grid
    final origin = Offset(_leftPad + labelW + 8, h - _bottomPad);
    final chartW = w - origin.dx - _rightPad;
    final chartH = h - _topPad - _bottomPad;

    final axis = Paint()..color = const Color(0xFF9CA3AF)..strokeWidth = 1;
    final grid = Paint()..color = const Color(0xFFE5E7EB)..strokeWidth = 1;

    // X-axis baseline
    canvas.drawLine(origin, Offset(w - _rightPad, origin.dy), axis);

    // Vertical grid lines at 0, 25, 50, 75, 100%
    for (final f in [0, 25, 50, 75, 100]) {
      final x = origin.dx + (f / 100.0) * chartW;
      canvas.drawLine(Offset(x, _topPad), Offset(x, origin.dy), grid);

      final tick = TextPainter(
        text: TextSpan(
          text: '$f%',
          style: const TextStyle(fontSize: 10, color: Color(0xFF6B7280)),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tick.paint(canvas, Offset(x - tick.width / 2, origin.dy + 2));
    }

    // Compute bar height that fits everything (no scrolling)
    final n = items.length;
    final totalGaps = _gapY * (n + 1);
    final barH = math.max(_minBarH, (chartH - totalGaps) / n);

    final barPaint = Paint()..color = const Color(0xFF2563EB);
    final bgText = GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontSize: 12.5);
    final valText = const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF111827));

    // Draw rows
    for (int i = 0; i < n; i++) {
      final top = _topPad + _gapY + i * (barH + _gapY);
      final midY = top + barH / 2;

      // Label (left column)
      tp.text = TextSpan(text: label(items[i]), style: bgText);
      tp.layout(maxWidth: labelW);
      tp.paint(canvas, Offset(_leftPad, midY - tp.height / 2));

      // Bar length (clamp to 0..100%)
      final pct = valuePct(items[i]).clamp(0.0, 100.0);
      final len = (pct / 100.0) * chartW;

      // Bar
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, top, len, barH),
        const Radius.circular(_barRadius),
      );
      canvas.drawRRect(rr, barPaint);

      // Value text at bar end (inside or slightly after bar)
      final val = TextPainter(
        text: TextSpan(text: '${pct.toStringAsFixed(2)}%', style: valText),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: math.max(24, chartW));
      final vx = (origin.dx + len + 6).clamp(origin.dx + 6, origin.dx + chartW - val.width);
      val.paint(canvas, Offset(vx, midY - val.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _HBarFitPainter old) =>
      old.items != items || old.label != label || old.valuePct != valuePct;
}

// ===================== Shared Error widget =====================

class _Error extends StatelessWidget {
  const _Error({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.red),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF991B1B),
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
