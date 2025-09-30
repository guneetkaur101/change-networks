// =============================================================
// FILE: lib/screens/quote_matrix_page.dart
// THEME: Access-Levels style tables (capsule pills + hairline dividers)
// =============================================================

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import 'quote_matrix_api.dart';


enum QuoteTab { all, weeks, products, company, country, am }

const double _kPad = 12.0;
const double _kRadius = 12.0;

// Theme colors (matched to your reference)
const Color _kAccent = Color(0xFF0D6EFD); // blue accent
const Color _kHeader = Colors.white; // table head strip
const Color _kTrack = Color(0xFFE2E8F0); // borders / tracks
const Color _kDivider = Color(0xFFE9EEF5); // row separators (light)
const Color _kHairline = Color(0xFFF3F6FB); // ultra light hairline

// Capsule tones
const Color _pillBlueBg = Color(0xFFE9F2FF);
const Color _pillBlueFg = Color(0xFF0A58CA);
const Color _pillGrayBg = Color(0xFFF2F4F7);
const Color _pillGrayFg = Color(0xFF667085);

// New capsule style for country/AM/date pills (matching your ref)
const Color _newCapsuleBg = Color(0xFFE9F2FF);
const Color _newCapsuleBorder = Color(0xFFB8D4FF);
const Color _newCapsuleFg = Color(0xFF0A58CA);
// Status colors (used in master list pills)
const Color _kStatusWonBg = Color(0xFFD1FADF);
const Color _kStatusWonFg = Color(0xFF027A48);
const Color _kStatusOpenBg = Color(0xFFFEF0C7);
const Color _kStatusOpenFg = Color(0xFFB54708);
const Color _kStatusLostBg = Color(0xFFFEE4E2);
const Color _kStatusLostFg = Color(0xFFD92D20);
// Table tokens
const double _rowH = 46; // compact row height
const double _gutter = 16; // cell horizontal padding
const double _weeksColGap = 250; // gap between VALUE and COUNTRY in Weeks
const double _kRhsGap = 220; // gap before percent capsules in RHS tables

const Color _muted = Color(0xFF6B7280);
TextStyle get _tTitle =>
    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
TextStyle get _tHead => const TextStyle(
    fontSize: 12.5, letterSpacing: .6, fontWeight: FontWeight.w700);
TextStyle get _tCell => const TextStyle(fontSize: 14.0, height: 1.0);
TextStyle get _tCellBold =>
    const TextStyle(fontSize: 14.0, fontWeight: FontWeight.w700);
TextStyle get _tSmall => const TextStyle(fontSize: 12, color: _muted);

class QuoteMatrixPage extends StatefulWidget {
  const QuoteMatrixPage({super.key});
  @override
  State<QuoteMatrixPage> createState() => _QuoteMatrixPageState();
}

class _QuoteMatrixPageState extends State<QuoteMatrixPage> {
  final _api = QuoteMatrixApi();
  final _searchCtrl = TextEditingController();

  QuoteTab _tab = QuoteTab.all;
  int _statusIndex = 5; // 0 Review,1 Open,2 Won,3 Lost,4 Expired,5 All

  // Data state
  List<QuoteSummary> _allQuotes = [];
  List<QuoteSummary> _statusQuotes = [];
  QuoteSummary? _selected;
  QuoteDetail? _detailedQuote;
  bool _isLoadingDetails = false;
  // Caching
  final Map<String, List<QuoteSummary>> _statusCache = {};
  QuoteMatrixWeekly? _weeklyMatrix;
  bool _isMatrixLoading = false;
  // Page-level loading
  bool _pageLoading = false;
  void _setLoading(bool v) {
    if (!mounted) return;
    setState(() => _pageLoading = v);
  }

  // Access Control
  String? _quoteAccess; // 'EV' | 'V' | 'NA'
  bool get _viewOnly => _quoteAccess == 'V';
  bool get _noAccess => _quoteAccess == 'NA';

  Timer? _deb;
  final Map<String, String> _amNames = {};
  // Formatting & Aggregation Cache
  final NumberFormat _nf = NumberFormat.decimalPattern();
  final DateFormat _df = DateFormat('d MMM yy');
  int _dataEpoch = 0;
  final Map<String, _GroupCache> _groupCache = {};

  // Paging State
  int _nextPage = 1;
  int _totalPages = 1;
  bool _isPaging = false;
  String? _lastSearchForPaging;
  String? _lastStatusForPaging;

  // Status/Delete
  static const List<String> _statusValues = [
    'review',
    'open',
    'won',
    'lost',
    'expired'
  ];
  bool _statusSaving = false;
  bool _deleting = false;

  // RHS Caches (Products, Country, AM)
  _GroupCache? _rhsProducts;
  _GroupCache? _rhsCountries;
  _GroupCache? _rhsAms;
  bool _rhsLoading = false;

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

  // ========================= DATA =========================

  Future<void> _bootstrap() async {
    _setLoading(true);
    try {
      // 1) Use the existing app session from AuthProvider
      final auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn || auth.cookie == null || auth.cookie!.isEmpty) {
        _snack('Please login first to access Quotes');
        _setLoading(false);
        return;
      }
      _api.setSessionCookie(auth.cookie!);

      // 2) Check for access level
      _quoteAccess = await _api.getQuoteMatrixAccess();
      if (!mounted) return;

      // 3) Short-circuit if no access
      if (_noAccess) {
        setState(() {}); // to trigger rebuild with no-access view
        return;
      }

      // 4) Proceed with data loading
      final ams = await _api.getAccountManagers();
      for (final am in ams) {
        _amNames[am.id] = am.name;
      }
      await _loadAll();
      await _loadRhsPanels();
    } catch (e) {
      if (mounted) _snack('Init failed: $e');
    } finally {
      _setLoading(false);
    }
  }

  Future<void> _loadRhsPanels({String? search}) async {
    setState(() => _rhsLoading = true);
    try {
      final prods = await _api.getQuoteProductsAgg(search: search);
      final countries = await _api.getQuoteCountriesAgg(search: search);
      final ams = await _api.getQuoteAmsAgg(search: search);

      _GroupCache toCache(List<QuoteAggRow> src,
          {String? Function(String)? label}) {
        final rows = src
            .map((r) => _GroupRow(
          label != null
              ? (label(r.key) ?? 'N/A')
              : (r.key.isEmpty ? 'N/A' : r.key),
          r.qty,
          r.value,
        ))
            .toList()
          ..sort((a, b) => b.val.compareTo(a.val));
        final totalQty = rows.fold<num>(0, (s, r) => s + r.qty);
        final totalVal = rows.fold<num>(0, (s, r) => s + r.val);
        return _GroupCache(rows, totalQty, totalVal);
      }

      setState(() {
        _rhsProducts = toCache(prods);
        _rhsCountries = toCache(countries, label: (key) => _countryTitle(key));
        _rhsAms = toCache(ams, label: (id) => _amNames[id] ?? 'N/A');
      });
    } catch (_) {
      _snack('Failed to load summary data');
    } finally {
      if (mounted) setState(() => _rhsLoading = false);
    }
  }

  void _clearCaches() {
    _dataEpoch++;
    _groupCache.clear();
    _statusCache.clear();
  }

  Future<void> _loadAll({String? search, bool keep = false}) async {
    try {
      _setLoading(true);
      _lastSearchForPaging = search;
      _lastStatusForPaging = null;
      final first = await _api.getQuotesPage(page: 1, search: search);
      if (!mounted) return;
      setState(() {
        _allQuotes = first.items;
        _statusQuotes = [];
        _nextPage = 2;
        _totalPages = first.totalPages;

        if (!keep) {
          _selected = _allQuotes.isNotEmpty ? _allQuotes.first : null;
          if (_selected != null) {
            _loadDetails(_selected!.id);
          } else {
            _detailedQuote = null;
          }
        }
        _clearCaches();
      });
    } finally {
      _setLoading(false);
    }
    _appendRemainingPages();
  }

  Future<void> _appendRemainingPages() async {
    if (_isPaging) return;
    _isPaging = true;

    final search = _lastSearchForPaging;
    final status = _lastStatusForPaging;

    try {
      while (mounted && _nextPage <= _totalPages) {
        final page = await _api.getQuotesPage(
            page: _nextPage, status: status, search: search);
        if (!mounted) return;

        setState(() {
          if (status == null) {
            _allQuotes.addAll(page.items);
          } else {
            _statusQuotes.addAll(page.items);
          }
          _nextPage++;
          _totalPages = page.totalPages;
          _groupCache.clear();
          _dataEpoch++;
        });
        await Future.delayed(const Duration(milliseconds: 8));
      }
    } finally {
      _isPaging = false;
      if (mounted) _dataEpoch++;
    }
  }

  Future<void> _loadWeeklyMatrix({String? search}) async {
    if (!mounted) return;
    setState(() => _isMatrixLoading = true);
    try {
      final matrix = await _api.getQuoteMatrix(search: search);
      if (mounted) setState(() => _weeklyMatrix = matrix);
    } catch (e) {
      if (mounted) _snack('Failed to load weekly matrix: $e');
    } finally {
      if (mounted) setState(() => _isMatrixLoading = false);
    }
  }

  Future<void> _loadDetails(String quoteId) async {
    setState(() {
      _isLoadingDetails = true;
      _detailedQuote = null;
    });
    try {
      final details = await _api.getQuoteDetails(quoteId);
      if (mounted) {
        setState(() {
          _detailedQuote = details;
          _isLoadingDetails = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingDetails = false);
        _snack('Failed to load quote details: $e');
      }
    }
  }

  Future<void> _loadByStatus(String status) async {
    try {
      _setLoading(true);
      _lastStatusForPaging = status;
      _lastSearchForPaging = _searchCtrl.text.trim();
      final first = await _api.getQuotesPage(
          page: 1, status: status, search: _lastSearchForPaging);
      if (!mounted) return;
      setState(() {
        _statusQuotes = first.items;
        _nextPage = 2;
        _totalPages = first.totalPages;
        _selected = _statusQuotes.isNotEmpty ? _statusQuotes.first : null;
        if (_selected != null) {
          _loadDetails(_selected!.id);
        } else {
          _detailedQuote = null;
        }
        _dataEpoch++;
        _groupCache.clear();
      });
    } finally {
      _setLoading(false);
    }
    _appendRemainingPages();
  }

  // ========================= EVENTS =========================

  Future<void> _onSearchChanged() async {
    _isPaging = false;
    _nextPage = 1;
    _totalPages = 1;
    _lastSearchForPaging = _searchCtrl.text.trim();
    _lastStatusForPaging = (_statusIndex != 5)
        ? const {
      0: 'review',
      1: 'open',
      2: 'won',
      3: 'lost',
      4: 'expired'
    }[_statusIndex]
        : null;
    final search = _searchCtrl.text.trim();
    _clearCaches();
    _loadWeeklyMatrix(search: search);
    _loadRhsPanels(search: search);

    if (_statusIndex != 5) {
      const map = {0: 'review', 1: 'open', 2: 'won', 3: 'lost', 4: 'expired'};
      await _loadByStatus(map[_statusIndex]!);
    } else {
      await _loadAll(search: search, keep: true);
    }
  }

  Future<void> _updateStatus(QuoteDetail q, String newStatus) async {
    setState(() => _statusSaving = true);
    try {
      await _api.updateQuoteStatus(id: q.id, quoteStatus: newStatus);
      _applyStatusToLists(q.id, newStatus);
      await _loadDetails(q.id);
      _snack('Status updated to ${newStatus.toUpperCase()}');
    } catch (e) {
      _snack('Failed to update status: $e');
    } finally {
      if (mounted) setState(() => _statusSaving = false);
    }
  }

  // ===== Status-change dialog =====

  Future<String?> _showStatusRemarkDialog({
    required String targetStatus, // e.g., 'expired'
    String initialRemark = '',
  }) async {
    final ctrl = TextEditingController(text: initialRemark);
    int wordLimit = 120;

    String _countWords(String s) {
      final words = s.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty);
      return words.length.toString();
    }

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(builder: (context, setSt) {
          final wordsNow = int.tryParse(_countWords(ctrl.text)) ?? 0;
          final over = wordsNow > wordLimit;

          final border = OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(
              color: over ? Colors.red : const Color(0xFF0D6EFD),
              width: 1.2,
            ),
          );

          return AlertDialog(
            shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            title: const Text(
              'Update Quote status',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RichText(
                    text: TextSpan(
                      style:
                      const TextStyle(color: Colors.black87, fontSize: 14),
                      children: [
                        const TextSpan(
                            text:
                            'Are you sure want to change quote status to '),
                        TextSpan(
                          text: targetStatus.toLowerCase(),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const TextSpan(text: '?'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter Remark (Max 120 words)',
                  style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.black54,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 140,
                  child: TextField(
                    controller: ctrl,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: InputDecoration(
                      hintText: 'Type your remark here...',
                      isDense: true,
                      contentPadding: const EdgeInsets.all(12),
                      enabledBorder: border,
                      focusedBorder: border,
                      fillColor: Colors.white,
                      filled: true,
                    ),
                    onChanged: (_) => setSt(() {}),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Words: $wordsNow/$wordLimit',
                    style: TextStyle(
                      fontSize: 12,
                      color: over ? Colors.red : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, null),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.black87,
                  padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: const BorderSide(color: Color(0xFFE2E8F0))),
                  backgroundColor: Colors.white,
                ),
                child: const Text('NO'),
              ),
              TextButton(
                onPressed:
                over ? null : () => Navigator.pop(context, ctrl.text.trim()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: const Color(0xFF0D6EFD),
                  padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                child: const Text('Yes'),
              ),
            ],
          );
        });
      },
    );
  }

  /// Same as your _updateStatus, but with an optional remark.
  /// If your API doesn't accept remark, it is simply ignored by the service method.
  Future<void> _updateStatusWithRemark(QuoteDetail q, String newStatus,
      {String? remark}) async {
    setState(() => _statusSaving = true);
    try {
      await _api.updateQuoteStatus(
          id: q.id, quoteStatus: newStatus, remark: remark);
      _applyStatusToLists(q.id, newStatus);
      await _loadDetails(q.id);
      _snack('Status updated to ${newStatus.toUpperCase()}');
    } catch (e) {
      _snack('Failed to update status: $e');
    } finally {
      if (mounted) setState(() => _statusSaving = false);
    }
  }

  Future<void> _confirmDelete(QuoteDetail q) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete quote?'),
        content: Text('This will permanently delete ${q.quoteNo}.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;

    setState(() => _deleting = true);
    try {
      await _api.deleteQuote(q.id);
      setState(() {
        _allQuotes.removeWhere((x) => x.id == q.id);
        _statusQuotes.removeWhere((x) => x.id == q.id);
        _selected = _statusQuotes.isNotEmpty
            ? _statusQuotes.first
            : (_allQuotes.isNotEmpty ? _allQuotes.first : null);
      });
      if (_selected != null) {
        await _loadDetails(_selected!.id);
      } else {
        setState(() => _detailedQuote = null);
      }
      _snack('Quote deleted');
    } catch (e) {
      _snack('Delete failed: $e');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _refreshCurrentView() {
    setState(() {
      _groupCache.clear();
      _dataEpoch++;
    });
    if (!_isPaging && _nextPage <= _totalPages) {
      _appendRemainingPages();
    }
    if (_tab == QuoteTab.products ||
        _tab == QuoteTab.country ||
        _tab == QuoteTab.am) {
      _loadRhsPanels(search: _searchCtrl.text.trim());
    }
  }

  // ========================= HELPERS =========================

  void _applyStatusToLists(String id, String newStatus) {
    void patch(List<QuoteSummary> list) {
      final i = list.indexWhere((x) => x.id == id);
      if (i != -1) {
        final o = list[i];
        list[i] = QuoteSummary(
          id: o.id,
          quoteNo: o.quoteNo,
          totalPrice: o.totalPrice,
          createdAt: o.createdAt,
          country: o.country,
          createdBy: o.createdBy,
          assignedCustomer: o.assignedCustomer,
          status: newStatus,
          currency: o.currency,
        );
      }
    }

    setState(() {
      patch(_allQuotes);
      patch(_statusQuotes);
    });
    if (_statusIndex != 5) {
      const map = {0: 'review', 1: 'open', 2: 'won', 3: 'lost', 4: 'expired'};
      final currentFilter = map[_statusIndex]!;
      if (newStatus != currentFilter) {
        setState(() {
          _statusQuotes.removeWhere((x) => x.id == id);
          if (_selected?.id == id) {
            _selected = _statusQuotes.isNotEmpty
                ? _statusQuotes.first
                : (_allQuotes.isNotEmpty ? _allQuotes.first : null);
            if (_selected != null) {
              _loadDetails(_selected!.id);
            } else {
              _detailedQuote = null;
            }
          }
        });
      }
    }
  }

  String _amTitle(String? id) =>
      (id == null || id.isEmpty) ? 'N/A' : (_amNames[id] ?? 'N/A');

  String _companyTitle(String? v) {
    if (v == null) return 'N/A';
    final s = v.trim();
    return s.isEmpty ? 'N/A' : s;
  }

  String _countryTitle(String? codeOrName) {
    if (codeOrName == null || codeOrName.isEmpty) return 'N/A';
    String s = codeOrName.trim();

    // Extract the country name if it's in "CODE NAME" format
    final parts = s.split(' ');
    if (parts.length > 1 &&
        parts.first.length == 2 &&
        parts.first.toUpperCase() == parts.first) {
      // If it looks like "AE United Arab Emirates", take "United Arab Emirates"
      s = parts.sublist(1).join(' ');
    } else if (s.length == 2 && s.toUpperCase() == s) {
      // If it's just a 2-letter code (e.g., "US"), look up the full name
      s = _countryNames[s.toUpperCase()] ?? s;
    }

    return _countryNames[s.toUpperCase()] ?? s; // Final lookup or use as is
  }

  bool _matchesSearch(QuoteSummary q) {
    final qstr = _searchCtrl.text.trim().toLowerCase();
    if (qstr.isEmpty) return true;

    final tokens = qstr.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    final hay = StringBuffer()
      ..write(_companyTitle(q.assignedCustomer))
      ..write(' ')
      ..write(q.quoteNo)
      ..write(' ')
      ..write(q.totalPrice.toString())
      ..write(' ')
      ..write(_countryTitle(q.country))
      ..write(' ')
      ..write(_amTitle(q.createdBy))
      ..write(' ')
      ..write(q.status ?? '')
      ..write(' ')
      ..write(_df.format(q.createdAt));
    final hayStr = hay.toString().toLowerCase();
    for (final t in tokens) {
      if (!hayStr.contains(t)) return false;
    }
    return true;
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  // ========================= UI ==========================

  @override
  Widget build(BuildContext context) {
    // Render a "No Access" page if access is denied.
    if (_noAccess) {
      return Scaffold(
        appBar: AppBar(title: const Text('Quote List')),
        body: const Center(
          child: Text("You don't have access to Quote Matrix"),
        ),
      );
    }

    if (_tab == QuoteTab.weeks && !_isMatrixLoading && _weeklyMatrix == null) {
      _loadWeeklyMatrix(search: _searchCtrl.text.trim());
    }

    final dataTableTheme = DataTableThemeData(
      headingRowColor: const MaterialStatePropertyAll(_kHeader),
      headingTextStyle:
      const TextStyle(fontWeight: FontWeight.w700, color: Colors.black87),
      dataTextStyle:
      const TextStyle(fontWeight: FontWeight.w500, color: Colors.black87),
      dividerThickness: 1,
      horizontalMargin: 12,
      columnSpacing: 28,
    );
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        titleSpacing: 12,
        title: const Text('Quote List',
            style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshCurrentView,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Stack(
        children: [
          DataTableTheme(
            data: dataTableTheme,
            child: Column(
              children: [
                _topToolbar(),
                Expanded(
                  child: switch (_tab) {
                    QuoteTab.all => _allMasterDetail(),
                    QuoteTab.weeks => _weeksTable(),
                    QuoteTab.products => _rhsCard(
                        title: 'Products',
                        cache: _rhsProducts,
                        secondColTitle: 'PRODUCT CODE'),
                    QuoteTab.company => _groupGrid(
                        title: 'Company',
                        secondColTitle: 'COMPANY',
                        groupKey: (q) => _companyTitle(q.assignedCustomer)),
                    QuoteTab.country => _rhsCard(
                        title: 'By Country',
                        cache: _rhsCountries,
                        secondColTitle: 'COUNTRY'),
                    QuoteTab.am => _rhsCard(
                        title: 'Account Manager',
                        cache: _rhsAms,
                        secondColTitle: 'AM'),
                  },
                ),
              ],
            ),
          ),
          if (_pageLoading) ...[
            const ModalBarrier(dismissible: false, color: Colors.white70),
            const Center(child: CircularProgressIndicator()),
          ],
        ],
      ),
    );
  }

  Widget _topToolbar() {
    // A fully transparent outline we can reuse for all states
    final zeroBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Colors.transparent, width: 0),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(_kPad, _kPad, _kPad, 8),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 8,
                      offset: const Offset(0, 2)),
                ],
              ),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search…',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: zeroBorder,
                  enabledBorder: zeroBorder,
                  focusedBorder: zeroBorder,
                  disabledBorder: zeroBorder,
                  errorBorder: zeroBorder,
                ),
                onChanged: (v) {
                  _deb?.cancel();
                  _deb = Timer(const Duration(milliseconds: 400),
                          () => _onSearchChanged());
                },
                onSubmitted: (_) => _onSearchChanged(),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton.icon(
            onPressed: () {},
            icon: const Icon(Icons.add),
            label: const Text('Add Quote'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _kAccent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
          ),
          const SizedBox(width: 10),
          _segmentedTabs(),
        ],
      ),
    );
  }

  Widget _segmentedTabs() {
    Widget chip(String label, QuoteTab value) {
      final sel = _tab == value;
      return ChoiceChip(
        label: Text(label),
        selected: sel,
        selectedColor: _kAccent,
        labelStyle: TextStyle(
          color: sel ? Colors.white : Colors.black87,
          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
        ),
        backgroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFFE2E8F0)),
        pressElevation: 0,
        onSelected: (_) => setState(() => _tab = value),
      );
    }

    return Wrap(
      spacing: 8,
      children: [
        chip('All', QuoteTab.all),
        chip('Weeks', QuoteTab.weeks),
        chip('Products', QuoteTab.products),
        chip('Company', QuoteTab.company),
        chip('Country', QuoteTab.country),
        chip('AM', QuoteTab.am),
      ],
    );
  }

  // ---------- Access-Levels styled RHS card ----------
  Widget _rhsCard({
    required String title,
    required String secondColTitle,
    required _GroupCache? cache,
  }) {
    return Padding(
      padding: EdgeInsets.all(_kPad),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFFE2E8F0)),
          borderRadius: BorderRadius.circular(_kRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header bar (title + muted totals)
            Padding(
              padding: EdgeInsets.all(_kPad),
              child: Row(
                children: [
                  Text(title, style: _tTitle),
                  const Spacer(),
                  if (cache != null)
                    DefaultTextStyle.merge(
                      style: _tSmall,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Total Qty: ${_nf.format(cache.totalQty)}'),
                          Padding(
                              padding:
                              const EdgeInsets.symmetric(horizontal: 8),
                              child: const Text('•')),
                          Text('Total Value: ${_nf.format(cache.totalVal)}'),
                        ],
                      ),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _refreshCurrentView,
                    splashRadius: 18,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: _kDivider),

            // Header strip
            Container(
              height: 40,
              decoration: BoxDecoration(
                color: _kHeader,
                borderRadius: BorderRadius.circular(_kRadius),
              ),
              child: Row(
                children: [
                  _th('#', flex: 7),
                  _th(secondColTitle.toUpperCase(), flex: 28),
                  _th('QTY', flex: 18, align: TextAlign.right),
                  _th('VALUE', flex: 22, align: TextAlign.right),
                  SizedBox(width: _kRhsGap),
                  _th('QTY %', flex: 20),
                  _th('VALUE %', flex: 20),
                ],
              ),
            ),
            Divider(height: 1, color: _kHairline),

            // Rows
            Expanded(
              child: _rhsLoading && cache == null
                  ? const Center(child: CircularProgressIndicator())
                  : (cache == null || cache.rows.isEmpty)
                  ? const Center(child: Text('No data'))
                  : ListView.builder(
                itemCount: cache.rows.length,
                itemBuilder: (_, i) {
                  final r = cache.rows[i];
                  final qtyPct = cache.totalQty == 0
                      ? 0.0
                      : (r.qty / cache.totalQty);
                  final valPct = cache.totalVal == 0
                      ? 0.0
                      : (r.val / cache.totalVal);
                  final qtyPctStr = '${(qtyPct * 100).round()}%';
                  final valPctStr = '${(valPct * 100).round()}%';

                  return Container(
                    height: _rowH,
                    decoration: const BoxDecoration(
                      border: Border(
                          bottom: BorderSide(
                              color: _kHairline, width: .6)),
                    ),
                    child: Row(
                      children: [
                        _tc(Text('${i + 1}', style: _tCell), flex: 7),
                        _tc(_nameCell(secondColTitle, r.name),
                            flex: 28),
                        _tc(Text(_nf.format(r.qty), style: _tCell),
                            flex: 18, align: TextAlign.right),
                        _tc(Text(_nf.format(r.val), style: _tCell),
                            flex: 22, align: TextAlign.right),
                        SizedBox(width: _kRhsGap),
                        _tc(
                            _metricBar(
                                pct: qtyPct,
                                labelRight: qtyPctStr),
                            flex: 20),
                        _tc(
                            _metricBar(
                                pct: valPct,
                                labelRight: valPctStr),
                            flex: 20),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // header cell
  Widget _th(String s, {int flex = 1, TextAlign align = TextAlign.left}) =>
      Expanded(
        flex: flex,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: _gutter),
          child: Align(
            alignment: align == TextAlign.right
                ? Alignment.centerRight
                : align == TextAlign.center
                ? Alignment.center
                : Alignment.centerLeft,
            child: Text(s, style: _tHead),
          ),
        ),
      );
  // table cell
  Widget _tc(Widget child, {int flex = 1, TextAlign? align}) => Expanded(
    flex: flex,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: _gutter),
      child: align == null
          ? child
          : Align(
        alignment: align == TextAlign.right
            ? Alignment.centerRight
            : align == TextAlign.center
            ? Alignment.center
            : Alignment.centerLeft,
        child: child,
      ),
    ),
  );
  Widget _metricBar({required double pct, required String labelRight}) {
    final double clamped = pct.clamp(0.0, 1.0);
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 6, // keep it slim like before
              child: Stack(children: [
                Container(color: _kTrack),
                FractionallySizedBox(
                    widthFactor: clamped, child: Container(color: _kAccent)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(labelRight, style: _tSmall),
      ],
    );
  }

  Widget _nameCell(String secondColTitle, String name) {
    final isCountry = secondColTitle.toUpperCase().contains('COUNTRY');
    if (!isCountry) {
      return Text(name, style: _tCellBold, overflow: TextOverflow.ellipsis);
    }
    return Text(_countryTitle(name),
        style: _tCellBold, overflow: TextOverflow.ellipsis);
  }

  // Capsule style for info pills (country, AM, date)
  Widget _capsuleSmall(String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: _newCapsuleBg,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: _newCapsuleBorder),
    ),
    child: Text(t,
        style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: _newCapsuleFg)),
  );
  // ---------- Master-Detail (left list + right detail) ----------
  Widget _allMasterDetail() {
    final list = _statusIndex == 5 ? _allQuotes : _statusQuotes;
    return Row(children: [
      SizedBox(
        width: 460,
        child: Column(children: [
          _statusChips(),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('No quotes'))
                : ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, __) =>
              const Divider(height: 1, color: _kDivider),
              itemBuilder: (c, i) {
                final q = list[i];
                final sel = _selected?.id == q.id;
                return InkWell(
                  onTap: () {
                    setState(() => _selected = q);
                    _loadDetails(q.id);
                  },
                  child: Container(
                    color: sel ? _pillBlueBg : null,
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_companyTitle(q.assignedCustomer),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              Text(NumberFormat.currency(symbol: '\$')
                                  .format(q.totalPrice)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  _capsuleSmall(_countryTitle(q.country)),
                                  _capsuleSmall(_amTitle(q.createdBy)),
                                  _capsuleSmall(_df.format(q.createdAt)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (q.status != null) _statusPill(q.status),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
      const VerticalDivider(width: 1, color: _kDivider),
      Expanded(child: _quoteDetailCard()),
    ]);
  }

  Widget _statusPill(String? status) {
    final s = status?.toLowerCase() ?? '';
    Color bg, fg;
    switch (s) {
      case 'won':
        bg = _kStatusWonBg;
        fg = _kStatusWonFg;
        break;
      case 'open':
        bg = _kStatusOpenBg;
        fg = _kStatusOpenFg;
        break;
      case 'lost':
      case 'expired':
        bg = _kStatusLostBg;
        fg = _kStatusLostFg;
        break;
      case 'review':
        bg = _pillBlueBg;
        fg = _kAccent;
        break;
      default:
        bg = _pillGrayBg;
        fg = _pillGrayFg;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration:
      BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text((status ?? '—').toUpperCase(),
          style: TextStyle(
              fontWeight: FontWeight.w700, color: fg, fontSize: 12)),
    );
  }

  Widget _statusChips() {
    final labels = ['Review', 'Open', 'Won', 'Lost', 'Expired', 'All'];
    final statuses = ['review', 'open', 'won', 'lost', 'expired'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 8,
          children: List<Widget>.generate(labels.length, (i) {
            final sel = i == _statusIndex;
            return ChoiceChip(
              selected: sel,
              label: Text(labels[i]),
              selectedColor: _pillBlueBg,
              side: const BorderSide(color: Color(0xFFB8D4FF)),
              labelStyle: TextStyle(
                  color: sel ? _kAccent : null,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500),
              onSelected: (_) {
                setState(() => _statusIndex = i);
                if (i == 5) {
                  _loadAll();
                } else {
                  _loadByStatus(statuses[i]);
                }
              },
            );
          }),
        ),
      ),
    );
  }

  Widget _statusDropdown(QuoteDetail q) {
    final items = _statusValues
        .map((s) => DropdownMenuItem(
      value: s,
      child: Text(s.toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.w700)),
    ))
        .toList();
    return Container(
      decoration: BoxDecoration(
        color: _pillBlueBg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFB8D4FF)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _statusValues.contains(q.status) ? q.status : 'review',
          items: items,
          isDense: true,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: _kAccent),
          borderRadius: BorderRadius.circular(12), // curved menu corners
          dropdownColor: Colors.white, // clean menu bg
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: _kAccent, // blue text in the pill
          ),
          onChanged: (_statusSaving || _viewOnly)
              ? null
              : (sel) async {
            if (sel == null || sel == q.status) return;

            // 1) Ask for confirmation + remark
            final remark = await _showStatusRemarkDialog(
              targetStatus: sel,
              initialRemark: q.statusReason ?? '',
            );
            if (remark == null) return; // user pressed NO / cancelled

            // 2) Proceed with update, send remark
            await _updateStatusWithRemark(q, sel, remark: remark);
          },
        ),
      ),
    );
  }

  Widget _quoteDetailCard() {
    if (_isLoadingDetails) {
      return const Center(child: CircularProgressIndicator());
    }
    final q = _detailedQuote;
    if (q == null) {
      return const Center(child: Text("Select a quote to see details"));
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Card(
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(_kRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(q.quoteNo,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700)),
                  Text(_df.format(q.createdAt),
                      style: TextStyle(color: Colors.grey.shade700)),
                  const SizedBox(height: 8),
                  Text(_amTitle(q.createdBy)),
                  Text(_countryTitle(q.country)),
                  Text(q.currency),
                ]),
              ),
              const SizedBox(width: 8),
              _statusDropdown(q),
              const SizedBox(width: 8),
              IconButton(
                onPressed: (_deleting || _viewOnly) ? null : () => _confirmDelete(q),
                tooltip: 'Delete',
                icon: _deleting
                    ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.delete_outline, size: 18),
              ),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: Column(children: [
                Container(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _kHeader,
                    borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(8)),
                    border: Border.all(color: Colors.black12),
                  ),
                  child: Row(children: const [
                    SizedBox(
                        width: 40,
                        child:
                        Text('#', style: TextStyle(fontWeight: FontWeight.w700))),
                    SizedBox(
                        width: 60,
                        child: Text('QTY',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    Expanded(
                        flex: 2,
                        child: Text('MODEL',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    Expanded(
                        flex: 3,
                        child: Text('DESCRIPTION',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    SizedBox(
                        width: 120,
                        child: Text('UNIT PRICE',
                            textAlign: TextAlign.right,
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    SizedBox(
                        width: 120,
                        child: Text('LINE TOTAL',
                            textAlign: TextAlign.right,
                            style: TextStyle(fontWeight: FontWeight.w700))),
                  ]),
                ),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: Colors.grey.shade300),
                        right: BorderSide(color: Colors.grey.shade300),
                      ),
                    ),
                    child: ListView.separated(
                      itemCount: q.products.length,
                      separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: _kDivider),
                      itemBuilder: (c, i) {
                        final p = q.products[i];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          child: Row(children: [
                            SizedBox(width: 40, child: Text('${i + 1}')),
                            SizedBox(width: 60, child: Text(p.qty.toString())),
                            Expanded(flex: 2, child: Text(p.model)),
                            Expanded(
                                flex: 3,
                                child: Text(p.description,
                                    overflow: TextOverflow.ellipsis)),
                            SizedBox(
                                width: 120,
                                child: Text(_nf.format(p.unitPrice),
                                    textAlign: TextAlign.right)),
                            SizedBox(
                                width: 120,
                                child: Text(_nf.format(p.lineTotal),
                                    textAlign: TextAlign.right)),
                          ]),
                        );
                      },
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.black12),
                    borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(8)),
                  ),
                  child: Row(children: [
                    const Spacer(),
                    const Text('Total:'),
                    const SizedBox(width: 12),
                    Text(NumberFormat.currency(symbol: '\$').format(q.totalPrice),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: const Color(0xFFFFF7D6),
                  borderRadius: BorderRadius.circular(8)),
              child: Text('Quote Remark: ${q.statusReason ?? '—'}'),
            ),
          ]),
        ),
      ),
    );
  }

  // ===================== Weeks (Access-Levels styling + big gap) =====================
  Widget _weeksTable() {
    if (_isMatrixLoading && _weeklyMatrix == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_weeklyMatrix == null) {
      return const Center(child: Text('No weekly data available.'));
    }

    final years = _weeklyMatrix!.years;

    return ListView.builder(
      itemCount: years.length,
      itemBuilder: (context, yi) {
        final y = years[yi];

        // Flatten quotes for the year (we keep numbering per year)
        final quotes = <QuoteSummary>[];
        for (final w in y.weeks) {
          quotes.addAll(w.quotes);
        }
        if (quotes.isEmpty) return const SizedBox.shrink();

        return Padding(
          padding: EdgeInsets.all(_kPad),
          child: Card(
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: Color(0xFFE2E8F0)),
              borderRadius: BorderRadius.circular(_kRadius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Title bar
                Padding(
                  padding: EdgeInsets.all(_kPad),
                  child: Row(
                    children: [
                      Text('Year ${y.year}', style: _tTitle),
                      const Spacer(),
                      Text('Rows: ${_nf.format(quotes.length)}', style: _tSmall),
                    ],
                  ),
                ),
                Divider(height: 1, color: _kDivider),

                // Table header (uppercased; big VALUE→COUNTRY gap)
                Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: _kHeader,
                    borderRadius: BorderRadius.circular(_kRadius),
                  ),
                  child: Row(
                    children: [
                      _th('#', flex: 7),
                      _th('NAME', flex: 30),
                      _th('QUOTE#', flex: 20),
                      _th('VALUE', flex: 25, align: TextAlign.right),
                      SizedBox(width: _weeksColGap),
                      _th('COUNTRY', flex: 30),
                      _th('AM', flex: 24),
                    ],
                  ),
                ),
                Divider(height: 1, color: _kHairline),

                // Rows
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: quotes.length,
                  separatorBuilder: (_, __) =>
                      Divider(height: 1, thickness: .5, color: _kHairline),
                  itemBuilder: (_, i) {
                    final q = quotes[i];
                    return Container(
                      height: _rowH,
                      decoration: const BoxDecoration(
                        border: Border(
                            bottom: BorderSide(color: _kHairline, width: .5)),
                      ),
                      child: Row(
                        children: [
                          _tc(Text('${i + 1}', style: _tCell), flex: 7),
                          _tc(
                              Text(_companyTitle(q.assignedCustomer),
                                  style: _tCellBold,
                                  overflow: TextOverflow.ellipsis),
                              flex: 30),
                          _tc(
                              Text(q.quoteNo,
                                  style: _tCell,
                                  overflow: TextOverflow.ellipsis),
                              flex: 20),
                          _tc(Text(_nf.format(q.totalPrice), style: _tCell),
                              flex: 25, align: TextAlign.right),
                          SizedBox(width: _weeksColGap),
                          _tc(
                            Text(_countryTitle(q.country),
                                style: _tCell, overflow: TextOverflow.ellipsis),
                            flex: 30,
                          ),
                          _tc(
                              Text(_amTitle(q.createdBy),
                                  style: _tCell,
                                  overflow: TextOverflow.ellipsis),
                              flex: 24),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // --------- Grouped grid (Company) using same styling ----------
  Widget _groupGrid({
    required String title,
    required String secondColTitle,
    required String Function(QuoteSummary q) groupKey,
  }) {
    final base = _statusIndex == 5 ? _allQuotes : _statusQuotes;
    final items = base.where(_matchesSearch).toList();

    final searchKey = _searchCtrl.text.trim().toLowerCase();
    final cacheKey = '$_dataEpoch|$secondColTitle|$_statusIndex|$searchKey';

    _GroupCache cache = _groupCache[cacheKey] ??
        (() {
          final Map<String, _Agg> agg = {};
          num totalQty = 0;
          num totalVal = 0;

          for (final q in items) {
            final k = groupKey(q);
            final a = agg.putIfAbsent(k, () => _Agg());
            a.qty += 1;
            a.value += q.totalPrice;
            totalQty += 1;
            totalVal += q.totalPrice;
          }

          final rows = agg.entries
              .map((e) =>
              _GroupRow(e.key.isEmpty ? 'N/A' : e.key, e.value.qty, e.value.value))
              .toList()
            ..sort((a, b) => b.val.compareTo(a.val));

          final c = _GroupCache(rows, totalQty, totalVal);
          _groupCache[cacheKey] = c;
          return c;
        })();
    final rows = cache.rows;

    return Padding(
      padding: EdgeInsets.all(_kPad),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFFE2E8F0)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            // Title bar
            Padding(
              padding: EdgeInsets.all(_kPad),
              child: Row(
                children: [
                  Text(title, style: _tTitle),
                  const Spacer(),
                  DefaultTextStyle.merge(
                    style: _tSmall,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Total Qty: ${_nf.format(cache.totalQty)}'),
                        Padding(
                            padding:
                            const EdgeInsets.symmetric(horizontal: 8),
                            child: const Text('•')),
                        Text('Total Value: ${_nf.format(cache.totalVal)}'),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Tooltip(
                    message: 'Refresh',
                    child: IconButton(
                        onPressed: _refreshCurrentView,
                        icon: const Icon(Icons.refresh),
                        splashRadius: 18),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: _kDivider),

            // Table header
            Container(
              height: 40,
              decoration: BoxDecoration(
                  color: _kHeader, borderRadius: BorderRadius.circular(_kRadius)),
              child: Row(
                children: [
                  _th('#', flex: 7),
                  _th(secondColTitle.toUpperCase(), flex: 28),
                  _th('QTY', flex: 18, align: TextAlign.right),
                  _th('VALUE', flex: 22, align: TextAlign.right),
                  SizedBox(width: _kRhsGap),
                  _th('QTY %', flex: 20),
                  _th('VALUE %', flex: 20),
                ],
              ),
            ),
            Divider(height: 1, color: _kHairline),

            // Rows
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No data'))
                  : ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) {
                  final r = rows[i];
                  final qtyPct = cache.totalQty == 0
                      ? 0.0
                      : r.qty / cache.totalQty;
                  final valPct = cache.totalVal == 0
                      ? 0.0
                      : r.val / cache.totalVal;

                  return Container(
                    height: _rowH,
                    decoration: const BoxDecoration(
                      border: Border(
                          bottom:
                          BorderSide(color: _kHairline, width: .6)),
                    ),
                    child: Row(
                      children: [
                        _tc(Text('${i + 1}', style: _tCell), flex: 7),
                        _tc(
                            Text(r.name,
                                overflow: TextOverflow.ellipsis,
                                style: _tCellBold),
                            flex: 28),
                        _tc(Text(_nf.format(r.qty), style: _tCell),
                            flex: 18, align: TextAlign.right),
                        _tc(Text(_nf.format(r.val), style: _tCell),
                            flex: 22, align: TextAlign.right),
                        SizedBox(width: _kRhsGap),
                        _tc(
                            _metricBar(
                                pct: qtyPct,
                                labelRight:
                                '${(qtyPct * 100).round()}%'),
                            flex: 20),
                        _tc(
                            _metricBar(
                                pct: valPct,
                                labelRight:
                                '${(valPct * 100).round()}%'),
                            flex: 20),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- Helper classes for aggregation and caching ---
class _Agg {
  num qty = 0;
  num value = 0;
}

class _GroupRow {
  final String name;
  final num qty;
  final num val;
  _GroupRow(this.name, this.qty, this.val);
}

class _GroupCache {
  final List<_GroupRow> rows;
  final num totalQty;
  final num totalVal;
  _GroupCache(this.rows, this.totalQty, this.totalVal);
}

// Common aliases & 3-letter → 2-letter
const Map<String, String> _countryAliasTo2 = {
  // North America
  'UNITED STATES': 'US', 'USA': 'US', 'UNITED STATES OF AMERICA': 'US',
  'CANADA': 'CA', 'CAN': 'CA',
  // Europe
  'UNITED KINGDOM': 'GB', 'GREAT BRITAIN': 'GB', 'UK': 'GB', 'GBR': 'GB',
  'GERMANY': 'DE', 'DEU': 'DE',
  'FRANCE': 'FR', 'FRA': 'FR',
  'ITALY': 'IT', 'ITA': 'IT',
  'SPAIN': 'ES', 'ESP': 'ES',
  'NETHERLANDS': 'NL', 'HOLLAND': 'NL', 'NLD': 'NL',
  // Middle East (GCC)
  'UNITED ARAB EMIRATES': 'AE', 'UAE': 'AE', 'U.A.E': 'AE', 'ARE': 'AE',
  'UNITED ARB EMIRATES': 'AE', // common typo
  'SAUDI ARABIA': 'SA', 'SAUDI': 'SA', 'KSA': 'SA', 'SAU': 'SA',
  'BAHRAIN': 'BH', 'BHR': 'BH',
  'QATAR': 'QA', 'QAT': 'QA',
  'OMAN': 'OM', 'OMN': 'OM',
  'KUWAIT': 'KW', 'KWT': 'KW',
  // Asia-Pacific
  'CHINA': 'CN', 'CHN': 'CN',
  'INDIA': 'IN', 'IND': 'IN',
  'SINGAPORE': 'SG', 'SGP': 'SG',
  'AUSTRALIA': 'AU', 'AUS': 'AU',
  'JAPAN': 'JP', 'JPN': 'JP',
  'SOUTH KOREA': 'KR', 'KOREA': 'KR', 'KOR': 'KR',
  'MALAYSIA': 'MY', 'MYS': 'MY',
  'ALAND ISLANDS': 'AX', // Adding Aland Islands
};
// Country names (code → full name)
const Map<String, String> _countryNames = {
  'US': 'United States',
  'AE': 'United Arab Emirates',
  'GB': 'United Kingdom',
  'UK': 'United Kingdom',
  'IN': 'India',
  'CN': 'China',
  'DE': 'Germany',
  'FR': 'France',
  'IT': 'Italy',
  'ES': 'Spain',
  'NL': 'Netherlands',
  'SA': 'Saudi Arabia',
  'QA': 'Qatar',
  'OM': 'Oman',
  'KW': 'Kuwait',
  'BH': 'Bahrain',
  'SG': 'Singapore',
  'AU': 'Australia',
  'CA': 'Canada',
  'JP': 'Japan',
  'KR': 'South Korea',
  'MY': 'Malaysia',
  'AX': 'Aland Islands', // Adding Aland Islands
};