// lib/widgets/sidebar.dart
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;

import '../providers/auth_provider.dart';
import '../services/auth_service.dart'; // only for baseUrl

class SideNavbar extends StatefulWidget {
  final int selectedIndex;
  final int? selectedDropdownIndex;
  final void Function(String label, int index, [int? dropdownIndex])? onSelect;

  const SideNavbar({
    super.key,
    this.selectedIndex = 0,
    this.selectedDropdownIndex,
    this.onSelect,
  });

  @override
  State<SideNavbar> createState() => _SideNavbarState();
}

class _SideNavbarState extends State<SideNavbar> with WidgetsBindingObserver {
  int? expandedDropdownIndex;
  bool isCollapsed = false;

  Map<String, String> _access = {};

  bool _meLoading = false;
  bool _meLoaded = false;
  bool _meSuccess = false;

  String? _cookieUsed;
  Timer? _pollTimer;
  static const Duration _pollEvery = Duration(seconds: 4);

  void expandSidebar() {
    if (isCollapsed) setState(() => isCollapsed = false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    expandedDropdownIndex = widget.selectedIndex == widget.selectedDropdownIndex
        ? widget.selectedIndex
        : null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _cookieUsed != null) {
      _fetchMe(_cookieUsed!, silent: false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = Provider.of<AuthProvider>(context);
    final cookie = auth.cookie;

    if (auth.isLoggedIn && cookie != null && cookie.isNotEmpty && cookie != _cookieUsed) {
      _cookieUsed = cookie;
      _fetchMe(cookie, silent: false);
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(_pollEvery, (_) {
        if (_cookieUsed != null) _fetchMe(_cookieUsed!, silent: true);
      });
    }

    if (!auth.isLoggedIn || cookie == null || cookie.isEmpty) {
      _pollTimer?.cancel();
      _cookieUsed = null;
      setState(() {
        _access.clear();
        _meLoading = false;
        _meLoaded = false;
        _meSuccess = false;
      });
    }
  }

  Future<void> _fetchMe(String cookie, {bool silent = true}) async {
    if (!silent) {
      setState(() {
        _meLoading = true;
        _meLoaded = false;
        _meSuccess = false;
      });
    }

    try {
      final url = Uri.parse('${AuthService.baseUrl}/api/v1/admin/me');

      final cookiePreview = cookie.substring(0, math.min(cookie.length, 140));
      print('🟦 [SideNavbar] GET $url');
      print('🟦 [SideNavbar] Cookie (first 140): $cookiePreview${cookie.length > 140 ? '...' : ''}');

      final resp = await http.get(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Cookie': cookie, // EXACTLY like your StockService
        },
      );

      print('🟦 [SideNavbar] status: ${resp.statusCode}');
      print('🟦 [SideNavbar] body: ${resp.body}');

      Map<String, dynamic> body;
      try {
        body = jsonDecode(resp.body) as Map<String, dynamic>;
      } catch (e) {
        print('🟥 [SideNavbar] JSON decode failed: $e');
        if (!silent) {
          setState(() {
            _meLoading = false;
            _meLoaded = true;
            _meSuccess = false;
          });
        }
        return;
      }

      // Treat as success only if both 200 and success=true
      final bool success = resp.statusCode == 200 && (body['success'] == true);

      final data = (body['data'] ?? {}) as Map<String, dynamic>;
      final access = (data['access'] ?? {}) as Map<String, dynamic>;
      final next = <String, String>{};
      access.forEach((k, v) => next[k] = (v ?? '').toString());

      // Only rebuild when visible set changes
      final before = _visibleKeys(_access);
      final after = _visibleKeys(next);
      final changed = !_setEquals(before, after);

      if (changed) {
        print('🟩 [SideNavbar] Visible modules changed');
        print('   before: ${before.toList()..sort()}');
        print('   after : ${after.toList()..sort()}');
        if (mounted) setState(() => _access = next);
      } else {
        _access = next; // keep latest map without forcing rebuilds
      }

      if (!silent && mounted) {
        setState(() {
          _meLoading = false;
          _meLoaded = true;
          _meSuccess = success;
        });
      } else {
        _meLoading = false;
        _meLoaded = true;
        _meSuccess = success;
      }
    } catch (e) {
      print('🟥 [SideNavbar] /me error: $e');
      if (!silent && mounted) {
        setState(() {
          _meLoading = false;
          _meLoaded = true;
          _meSuccess = false;
        });
      } else {
        _meLoading = false;
        _meLoaded = true;
        _meSuccess = false;
      }
    }
  }

  Set<String> _visibleKeys(Map<String, String> src) =>
      src.entries.where((e) => _isVisible(e.value)).map((e) => e.key).toSet();

  bool _setEquals(Set<String> a, Set<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final k in a) {
      if (!b.contains(k)) return false;
    }
    return true;
  }

  // visible if contains access=V or access=EV (case-insensitive)
  bool _isVisible(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    final m = RegExp(r'access\s*=\s*([A-Za-z]+)', caseSensitive: false).firstMatch(raw);
    final v = (m?.group(1) ?? '').toUpperCase();
    return v == 'V' || v == 'EV';
  }

  bool _can(String key) => _isVisible(_access[key]);

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);

    const Color primaryBlue = Color(0xFF0078D7);
    const Color unselectedColor = Color(0xFF2C3E50);
    final Color hoverColor = Colors.grey[300]!;

    final List<_NavItem> items = [];

    // 1) Always show Dashboard so the rail is never blank
    items.add(_NavItem.asset('Dashboard', 'assets/icons/dashboard.png', 'assets/icons/dashboardfill.png'));

    // 2) Map API "home" -> "Analystics dashboard" page
    if (_can('home')) {
      items.add(_NavItem.icon('Analystics dashboard', Icons.pie_chart_outline, Icons.pie_chart));
    }

    if (_can('promotion')) {
      items.add(_NavItem.asset('Promotion', 'assets/icons/promotions.png', 'assets/icons/promotions fill.png'));
    }
    if (_can('productList')) {
      items.add(_NavItem.asset('Stock List', 'assets/icons/stock.png', 'assets/icons/stockfill.png'));
    }
    if (_can('priceList')) {
      items.add(_NavItem.asset('Price List', 'assets/icons/price-list.png', 'assets/icons/pricelistfill.png'));
    }
    if (_can('costList')) {
      items.add(_NavItem.asset('Cost List', 'assets/icons/costlist.png', 'assets/icons/costlistfill.png'));
    }
    if (_can('order')) {
      items.add(_NavItem.asset('Order Matrix', 'assets/icons/order.png', 'assets/icons/orderfill.png'));
    }
    if (_can('customerList')) {
      items.add(_NavItem.asset('CRM', 'assets/icons/crm.png', 'assets/icons/crmfill.png'));
    }
    if (_can('gallery')) {
      items.add(_NavItem.asset('Gallery', 'assets/icons/gallery.png', 'assets/icons/galleryfill.png'));
    }

    // Quote Module
    final List<_NavItem> quoteChildren = [];
    if (_can('quoteMatrix')) {
      quoteChildren.add(_NavItem.asset('Quote Matrix', 'assets/icons/quote matrixfill.png', 'assets/icons/quote matrix.png'));
    }
    if (_can('quoteTool')) {
      quoteChildren.add(_NavItem.asset('Quote Tools', 'assets/icons/quotetool.png', 'assets/icons/quotetoolfill.png'));
    }
    if (quoteChildren.isNotEmpty) {
      items.add(_NavItem.dropdown(
        'Quote Module',
        iconData: Icons.request_quote,
        filledIconData: Icons.request_quote,
        children: quoteChildren,
      ));
    }

    if (_can('salesMatrix')) {
      items.add(_NavItem.asset('Sales Matrix', 'assets/icons/sale.png', 'assets/icons/salefill.png'));
    }
    if (_can('teams')) {
      items.add(_NavItem.asset('Teams', 'assets/icons/sale.png', 'assets/icons/salefill.png'));
    }

    // Settings
    final List<_NavItem> settingsChildren = [];
    if (_can('accessLevel')) {
      settingsChildren.add(_NavItem.icon('Access Level', Icons.admin_panel_settings_outlined, Icons.admin_panel_settings));
    }
    if (_can('userProfile')) {
      settingsChildren.add(_NavItem.icon('Profile', Icons.person_outline, Icons.person));
    }
    if (settingsChildren.isNotEmpty) {
      items.add(_NavItem.dropdown(
        'Settings',
        iconData: Icons.settings_outlined,
        filledIconData: Icons.settings,
        children: settingsChildren,
      ));
    }

    if (_can('weightList')) {
      items.add(_NavItem.icon('Weight List', Icons.monitor_weight_outlined, Icons.monitor_weight));
    }

    // Career
    final List<_NavItem> careerChildren = [];
    if (_can('job')) {
      careerChildren.add(_NavItem.icon('Job Postings', Icons.work_outline, Icons.work));
    }
    if (_can('candidate')) {
      careerChildren.add(_NavItem.icon('Job Applications', Icons.assignment_turned_in_outlined, Icons.assignment_turned_in));
    }
    if (careerChildren.isNotEmpty) {
      items.add(_NavItem.dropdown('Career', iconData: Icons.badge_outlined, filledIconData: Icons.badge, children: careerChildren));
    }

    if (_can('gplProduct') || _can('gplKeywords')) {
      items.add(_NavItem.asset('Cisco GPL', 'assets/icons/gpl.png', 'assets/icons/coinfill.png'));
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: isCollapsed ? 60 : 190,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: Color(0xFFE5E6EC), width: 1)),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Column(
            children: [
              // Header with logo + refresh button (handy during testing)
              SizedBox(
                height: 60,
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(4.0),
                        child: Image.asset('assets/icons/changelogo.png', fit: BoxFit.contain),
                      ),
                    ),

                  ],
                ),
              ),

              if (_meLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: SizedBox(height: 2, child: LinearProgressIndicator(minHeight: 2)),
                ),

              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    for (int i = 0; i < items.length; i++)
                      items[i].isDropdown
                          ? _NavDropdown(
                        item: items[i],
                        expanded: expandedDropdownIndex == i,
                        selectedDropdownIndex:
                        expandedDropdownIndex == i ? widget.selectedDropdownIndex : null,
                        onSelect: (subIdx) {
                          setState(() {
                            widget.onSelect?.call(items[i].children[subIdx].label, i, subIdx);
                            expandedDropdownIndex = i;
                          });
                        },
                        onTap: () {
                          setState(() {
                            expandedDropdownIndex = (expandedDropdownIndex == i) ? null : i;
                            widget.onSelect?.call(items[i].label, i, null);
                          });
                        },
                        isCollapsed: isCollapsed,
                        expandSidebar: expandSidebar,
                        selectedColor: primaryBlue,
                        unselectedColor: unselectedColor,
                        hoverColor: hoverColor,
                      )
                          : _NavTile(
                        item: items[i],
                        selected: widget.selectedIndex == i && expandedDropdownIndex == null,
                        onTap: () {
                          setState(() => expandedDropdownIndex = null);
                          widget.onSelect?.call(items[i].label, i);
                        },
                        isCollapsed: isCollapsed,
                        selectedColor: primaryBlue,
                        unselectedColor: unselectedColor,
                        textColor: unselectedColor,
                        hoverColor: hoverColor,
                      ),
                  ],
                ),
              ),
            ],
          ),

          // Collapse button
          Positioned(
            top: 0,
            bottom: 0,
            right: -12,
            child: Center(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.grey.shade300, width: 1),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: IconButton(
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  icon: Icon(isCollapsed ? Icons.chevron_right : Icons.chevron_left, size: 18, color: Colors.black87),
                  onPressed: () {
                    setState(() {
                      isCollapsed = !isCollapsed;
                      if (isCollapsed) expandedDropdownIndex = null;
                    });
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------- Nav item model --------------------------
class _NavItem {
  final String label;
  final String? iconPath;
  final String? filledIconPath;
  final IconData? iconData;
  final IconData? filledIconData;
  final bool isDropdown;
  final List<_NavItem> children;

  const _NavItem._({
    required this.label,
    this.iconPath,
    this.filledIconPath,
    this.iconData,
    this.filledIconData,
    this.isDropdown = false,
    this.children = const [],
  });

  factory _NavItem.asset(String label, String iconPath, String filledIconPath) =>
      _NavItem._(label: label, iconPath: iconPath, filledIconPath: filledIconPath);

  factory _NavItem.icon(String label, IconData icon, IconData filled) =>
      _NavItem._(label: label, iconData: icon, filledIconData: filled);

  factory _NavItem.dropdown(
      String label, {
        String? iconPath,
        String? filledPath,
        IconData? iconData,
        IconData? filledIconData,
        required List<_NavItem> children,
      }) =>
      _NavItem._(
        label: label,
        iconPath: iconPath,
        filledIconPath: filledPath,
        iconData: iconData,
        filledIconData: filledIconData,
        isDropdown: true,
        children: children,
      );
}

// ---------------------------- Single tile ---------------------------
class _NavTile extends StatefulWidget {
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;
  final bool isCollapsed;
  final Color selectedColor;
  final Color unselectedColor;
  final Color textColor;
  final Color hoverColor;

  const _NavTile({
    required this.item,
    required this.selected,
    required this.onTap,
    required this.isCollapsed,
    required this.selectedColor,
    required this.unselectedColor,
    required this.textColor,
    required this.hoverColor,
    super.key,
  });

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool isHover = false;
  OverlayEntry? overlayEntry;

  void showLabelOverlay(BuildContext context) {
    if (!widget.isCollapsed) return;
    final renderBox = context.findRenderObject() as RenderBox;
    final position = renderBox.localToGlobal(Offset.zero);
    overlayEntry = OverlayEntry(
      builder: (_) => Positioned(
        left: position.dx + renderBox.size.width + 1,
        top: position.dy + renderBox.size.height / 2 - 16,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.grey[900], borderRadius: BorderRadius.circular(16)),
            child: Text(widget.item.label, style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(overlayEntry!);
  }

  void removeLabelOverlay() {
    overlayEntry?.remove();
    overlayEntry = null;
  }

  Widget _buildIcon(bool selected, Color? tint) {
    if (widget.item.iconData != null || widget.item.filledIconData != null) {
      return Icon(
        selected ? (widget.item.filledIconData ?? widget.item.iconData) : (widget.item.iconData ?? Icons.circle),
        size: 20,
        color: selected ? widget.selectedColor : tint,
      );
    }
    final String? path = selected ? widget.item.filledIconPath : widget.item.iconPath;
    return Image.asset(path!, height: 20, width: 20, color: selected ? widget.selectedColor : null);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => isHover = true);
        showLabelOverlay(context);
      },
      onExit: (_) {
        setState(() => isHover = false);
        removeLabelOverlay();
      },
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          height: 46,
          padding: EdgeInsets.symmetric(horizontal: widget.isCollapsed ? 0 : 12),
          alignment: widget.isCollapsed ? Alignment.center : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: isHover ? widget.hoverColor : Colors.white,
            border: Border(
              left: BorderSide(
                color: widget.selected ? widget.selectedColor : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: widget.isCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              _buildIcon(widget.selected, null),
              if (!widget.isCollapsed) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.item.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: widget.selected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 14,
                      color: widget.selected ? widget.selectedColor : widget.textColor,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// --------------------------- Dropdown group -------------------------
class _NavDropdown extends StatefulWidget {
  final _NavItem item;
  final bool expanded;
  final int? selectedDropdownIndex;
  final Function(int) onSelect;
  final VoidCallback onTap;
  final bool isCollapsed;
  final VoidCallback expandSidebar;
  final Color selectedColor;
  final Color unselectedColor;
  final Color hoverColor;

  const _NavDropdown({
    required this.item,
    required this.expanded,
    required this.selectedDropdownIndex,
    required this.onSelect,
    required this.onTap,
    required this.isCollapsed,
    required this.expandSidebar,
    required this.selectedColor,
    required this.unselectedColor,
    required this.hoverColor,
    super.key,
  });

  @override
  State<_NavDropdown> createState() => _NavDropdownState();
}

class _NavDropdownState extends State<_NavDropdown> {
  bool isHover = false;
  OverlayEntry? overlayEntry;

  void showLabelOverlay(BuildContext context, String label) {
    if (!widget.isCollapsed) return;
    final renderBox = context.findRenderObject() as RenderBox;
    final position = renderBox.localToGlobal(Offset.zero);
    overlayEntry = OverlayEntry(
      builder: (_) => Positioned(
        left: position.dx + renderBox.size.width + 1,
        top: position.dy + renderBox.size.height / 2 - 16,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.grey[900], borderRadius: BorderRadius.circular(16)),
            child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(overlayEntry!);
  }

  void removeLabelOverlay() {
    overlayEntry?.remove();
    overlayEntry = null;
  }

  Widget _buildIcon(bool selected, Color? tint) {
    if (widget.item.iconData != null || widget.item.filledIconData != null) {
      return Icon(
        selected ? (widget.item.filledIconData ?? widget.item.iconData) : (widget.item.iconData ?? Icons.circle),
        size: 20,
        color: selected ? widget.selectedColor : tint,
      );
    }
    final String? path = selected ? widget.item.filledIconPath : widget.item.iconPath;
    return Image.asset(path!, height: 20, width: 20, color: selected ? widget.selectedColor : null);
  }

  @override
  void dispose() {
    removeLabelOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isSelected = widget.expanded && widget.selectedDropdownIndex == null;

    return Column(
      children: [
        MouseRegion(
          onEnter: (_) {
            setState(() => isHover = true);
            showLabelOverlay(context, widget.item.label);
          },
          onExit: (_) {
            setState(() => isHover = false);
            removeLabelOverlay();
          },
          child: InkWell(
            onTap: () {
              if (widget.isCollapsed) {
                widget.expandSidebar();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  if (widget.item.children.isNotEmpty) widget.onSelect(0);
                });
                return;
              }
              widget.onTap();
              if (widget.item.children.isNotEmpty) widget.onSelect(0);
            },
            child: Container(
              height: 46,
              width: double.infinity,
              decoration: BoxDecoration(
                color: isHover ? widget.hoverColor : Colors.white,
                border: Border(
                  left: BorderSide(
                    color: isSelected ? widget.selectedColor : Colors.transparent,
                    width: 3,
                  ),
                ),
              ),
              child: Stack(
                alignment: widget.isCollapsed ? Alignment.center : Alignment.centerLeft,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: widget.isCollapsed ? 0 : 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildIcon(isSelected, widget.unselectedColor),
                        if (!widget.isCollapsed) ...[
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              widget.item.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                fontSize: 14,
                                color: isSelected ? widget.selectedColor : widget.unselectedColor,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.item.children.isNotEmpty)
                    Positioned(
                      right: widget.isCollapsed ? 6 : 8,
                      child: Icon(
                        widget.expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                        size: widget.isCollapsed ? 14 : 18,
                        color: (isHover || isSelected) ? widget.selectedColor : widget.unselectedColor,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (widget.expanded && !widget.isCollapsed)
          Column(
            children: List.generate(widget.item.children.length, (idx) {
              final sub = widget.item.children[idx];
              return _NavTile(
                item: sub,
                selected: widget.selectedDropdownIndex == idx,
                onTap: () => widget.onSelect(idx),
                isCollapsed: widget.isCollapsed,
                selectedColor: widget.selectedColor,
                unselectedColor: widget.unselectedColor,
                textColor: widget.unselectedColor,
                hoverColor: widget.hoverColor,
              );
            }),
          ),
      ],
    );
  }
}
