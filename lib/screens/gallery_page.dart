// lib/screens/gallery.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api service_gallery.dart';

class GalleryPage extends StatefulWidget {
  const GalleryPage({super.key});
  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage>
    with AutomaticKeepAliveClientMixin<GalleryPage> {
  final ApiService _api = ApiService();

  bool _busy = true;
  String? _error;

  final TextEditingController _searchCtl = TextEditingController();
  Timer? _debounce;
  String? _switchSearchTerm;

  // Compact/small cards
  late final _switches = _SectionController(
    label: 'Switches',
    smallCards: true,
    addCategory: 'switches',
    loader: () => _api.getSwitches(limit: 12, page: 1, search: _switchSearchTerm),
  );
  late final _routers = _SectionController(
    label: 'Routers',
    smallCards: true,
    addCategory: 'routers',
    loader: () => _api.getRouters(limits: 12, page: 1),
  );
  late final _firewalls = _SectionController(
    label: 'Firewalls',
    smallCards: true,
    addCategory: 'firewalls',
    loader: () => _api.getFirewalls(limits: 12, page: 1),
  );
  late final _others = _SectionController(
    label: 'Others',
    smallCards: true,
    addCategory: 'others',
    loader: () => _api.getOthers(limits: 12, page: 1),
  );

  static const _pagePadding = EdgeInsets.fromLTRB(16, 8, 16, 24);
  final PageStorageBucket _bucket = PageStorageBucket();

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      await _api.login(
        email: 'test@gmail.com',
        password: '6d24bfe77dfe2f83a94af455da3fc7c9:b62b0bba7744a5db81d6efe3e2993528',
      );
      await Future.wait([
        _switches.load(),
        _routers.load(),
        _firewalls.load(),
        _others.load(),
      ]);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Failed to initialize: $e';
      });
    }
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    for (final s in [_switches, _routers, _firewalls, _others]) {
      s.reset();
    }
    await _bootstrap();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _performSearch(value.trim().isEmpty ? null : value.trim());
    });
  }

  Future<void> _performSearch(String? term) async {
    _switchSearchTerm = term;
    setState(() => _switches.loading = true);
    await _switches.load();
    if (!mounted) return;
    if (_switches.error != null) {
      _snack(_switches.error!, error: true);
    } else if (_switches.items.isEmpty) {
      _snack('No images found for that part code.', error: true);
    }
    setState(() {});
  }

  void _snack(String msg, {bool error = false}) {
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? cs.error : cs.primary,
        showCloseIcon: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = Theme.of(context);
    final sectionTitle = t.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700);

    if (_busy) return const _PageLoader();
    if (_error != null) return _PageError(message: _error!, onRetry: _refresh);

    return PageStorage(
      bucket: _bucket,
      child: SingleChildScrollView(
        key: const PageStorageKey('gallery-scroll'),
        padding: _pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Gallery', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const Spacer(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: SizedBox(
                    height: 40,
                    child: TextField(
                      controller: _searchCtl,
                      onChanged: _onSearchChanged,
                      onSubmitted: (v) => _performSearch(v.trim().isEmpty ? null : v.trim()),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search switches (e.g., WS-C2960G-48TC-L)',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: _searchCtl.text.isEmpty
                            ? null
                            : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _searchCtl.clear();
                            _performSearch(null);
                          },
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(onPressed: _refresh, icon: const Icon(Icons.refresh)),
              ],
            ),
            const SizedBox(height: 16),

            _SectionBlock(
              controller: _switches,
              titleStyle: sectionTitle,
              onViewAll: () => _openFull(_switches),
            ),
            const SizedBox(height: 18),
            _SectionBlock(
              controller: _routers,
              titleStyle: sectionTitle,
              onViewAll: () => _openFull(_routers),
            ),
            const SizedBox(height: 18),
            _SectionBlock(
              controller: _firewalls,
              titleStyle: sectionTitle,
              onViewAll: () => _openFull(_firewalls),
            ),
            const SizedBox(height: 18),
            _SectionBlock(
              controller: _others,
              titleStyle: sectionTitle,
              onViewAll: () => _openFull(_others),
            ),
          ],
        ),
      ),
    );
  }

  void _openFull(_SectionController section) {
    // Default Material transition (no Hero involved between pages)
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FullCategoryGrid(
        api: _api,
        section: section,
        loader: section.loader,
        loadMore: (page) {
          if (section == _switches) {
            return _api.getSwitches(limit: 24, page: page, search: _switchSearchTerm);
          }
          if (section == _routers) return _api.getRouters(limits: 24, page: page);
          if (section == _firewalls) return _api.getFirewalls(limits: 24, page: page);
          return _api.getOthers(limits: 24, page: page);
        },
        onDelete: (ids) => _api.deleteBulk(ids),
        onDeleteSingle: (id) => _api.deleteImage(id),
      ),
    ));
  }
}

class _PageLoader extends StatelessWidget {
  const _PageLoader();
  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.only(top: 80),
      child: CircularProgressIndicator(),
    ),
  );
}

class _PageError extends StatelessWidget {
  final String message;
  final Future<void> Function() onRetry;
  const _PageError({required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 80),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.error_outline, size: 56, color: t.colorScheme.error),
          const SizedBox(height: 10),
          Text('Couldn’t load gallery', style: t.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(message, style: t.textTheme.bodySmall, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
        ]),
      ),
    );
  }
}

class _SectionBlock extends StatelessWidget {
  final _SectionController controller;
  final TextStyle titleStyle;
  final VoidCallback onViewAll;

  const _SectionBlock({
    required this.controller,
    required this.titleStyle,
    required this.onViewAll,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.all(Radius.circular(18)),
        boxShadow: [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.04), blurRadius: 16, offset: Offset(0, 8)),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(controller.label, style: titleStyle),
              const Spacer(),
              TextButton.icon(onPressed: onViewAll, icon: const Icon(Icons.chevron_right), label: const Text('View All')),
            ],
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (context) {
              if (controller.loading) return const _GridSkeleton();
              if (controller.error != null) {
                return _InlineError(message: controller.error!, onRetry: controller.reload);
              }
              if (controller.items.isEmpty) return const _InlineEmpty();
              return _CardGrid(
                key: PageStorageKey('grid-${controller.label}'),
                items: controller.items,
                smallCards: controller.smallCards,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _InlineError({required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 12),
        Text(message, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
        const SizedBox(height: 12),
      ]),
    );
  }
}

class _InlineEmpty extends StatelessWidget {
  const _InlineEmpty();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(child: Text('No images yet', style: Theme.of(context).textTheme.bodyMedium)),
  );
}

class _CardGrid extends StatelessWidget {
  final List<GalleryItem> items;
  final bool smallCards;
  const _CardGrid({super.key, required this.items, required this.smallCards});

  int _cols(double w) {
    if (w >= 1500) return 6;
    if (w >= 1200) return 5;
    if (w >= 900) return 4;
    if (w >= 650) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = _cols(c.maxWidth);
      return GridView.builder(
        key: key,
        padding: const EdgeInsets.only(top: 6),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: smallCards ? 5 / 4 : 4 / 3,
        ),
        itemCount: math.min(items.length, 18),
        itemBuilder: (_, i) => _HoverGalleryCard(item: items[i]),
      );
    });
  }
}

/// NOTE: heroTag uses 'home:' namespace to avoid cross-route collisions.
class _HoverGalleryCard extends StatefulWidget {
  final GalleryItem item;
  const _HoverGalleryCard({required this.item});

  @override
  State<_HoverGalleryCard> createState() => _HoverGalleryCardState();
}

class _HoverGalleryCardState extends State<_HoverGalleryCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final heroTag = 'home:${widget.item.id}';
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Stack(
        children: [
          Positioned.fill(
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
              elevation: 0.8,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showDialog(context: context, builder: (_) => _DetailDialog(item: widget.item, heroTag: heroTag)),
                child: Column(
                  children: [
                    Expanded(
                      child: Hero(
                        tag: heroTag,
                        child: Ink.image(
                          image: NetworkImage(widget.item.url),
                          fit: BoxFit.cover,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.item.productCode,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.grid_on, size: 16, color: t.colorScheme.outline),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_hover)
            Positioned.fill(
              child: Container(
                decoration: const BoxDecoration(
                  color: Color.fromRGBO(0, 0, 0, 0.35),
                  borderRadius: BorderRadius.all(Radius.circular(14)),
                ),
                child: const Center(
                  child: Icon(Icons.remove_red_eye, size: 40, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GridSkeleton extends StatelessWidget {
  const _GridSkeleton();
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      int cols = 2;
      final w = c.maxWidth;
      if (w >= 1500) cols = 6;
      else if (w >= 1200) cols = 5;
      else if (w >= 900) cols = 4;
      else if (w >= 650) cols = 3;
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: cols * 2,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 4 / 3,
        ),
        itemBuilder: (_, __) => Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    });
  }
}

class _DetailDialog extends StatelessWidget {
  final GalleryItem item;
  final String heroTag; // new
  const _DetailDialog({required this.item, required this.heroTag});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940, maxHeight: 720),
        child: Column(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Hero(
                    tag: heroTag,
                    child: Image.network(item.url, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.productCode,
                      style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    label: const Text('Close'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () async {
                      final saveLoc = await getSaveLocation(
                        suggestedName: item.productCode.replaceAll('/', '_'),
                        acceptedTypeGroups: const [
                          XTypeGroup(label: 'images', extensions: ['jpg', 'jpeg', 'png', 'webp', 'avif'])
                        ],
                      );
                      if (saveLoc == null) return;
                      await ApiService().downloadTo(item.url, saveLoc.path);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text('Downloaded')));
                      }
                    },
                    icon: const Icon(Icons.download),
                    label: const Text('Download'),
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

class _SectionController {
  final String label;
  final bool smallCards;
  final String addCategory;
  final Future<GalleryResponse> Function() loader;

  _SectionController({
    required this.label,
    required this.loader,
    required this.addCategory,
    this.smallCards = false,
  });

  bool loading = true;
  String? error;
  List<GalleryItem> items = [];

  Future<void> load() async {
    loading = true;
    error = null;
    try {
      final r = await loader();
      items = r.items;
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
    }
  }

  void reset() {
    loading = true;
    error = null;
    items = [];
  }

  void reload() {
    load();
  }
}

class FullCategoryGrid extends StatefulWidget {
  final ApiService api;
  final _SectionController section;
  final Future<GalleryResponse> Function() loader;
  final Future<GalleryResponse> Function(int page) loadMore;

  final Future<void> Function(List<String> ids) onDelete;
  final Future<void> Function(String id) onDeleteSingle;

  const FullCategoryGrid({
    super.key,
    required this.api,
    required this.section,
    required this.loader,
    required this.loadMore,
    required this.onDelete,
    required this.onDeleteSingle,
  });

  @override
  State<FullCategoryGrid> createState() => _FullCategoryGridState();
}

class _FullCategoryGridState extends State<FullCategoryGrid>
    with AutomaticKeepAliveClientMixin<FullCategoryGrid> {
  final List<GalleryItem> _items = [];
  final Set<String> _selected = {};
  PaginationMeta? _meta;
  bool _loading = true;
  String? _error;
  int _page = 1;

  bool get _selectMode => _selected.isNotEmpty;
  bool get _allSelected => _items.isNotEmpty && _selected.length == _items.length;

  final ScrollController _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _init();
    _sc.addListener(() {
      if (!mounted) return;
      if (_meta?.hasMore == true &&
          _sc.position.pixels >= _sc.position.maxScrollExtent - 300 &&
          !_loading) {
        _loadMore();
      }
    });
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.loader();
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(r.items);
        _meta = r.meta;
        _page = 1;
        _selected.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!(_meta?.hasMore ?? false)) return;
    setState(() => _loading = true);
    try {
      final next = _page + 1;
      final r = await widget.loadMore(next);
      setState(() {
        _items.addAll(r.items);
        _meta = r.meta;
        _page = next;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Load more failed: $e')));
    } finally {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final ids = _selected.toList();
    await widget.onDelete(ids);
    setState(() {
      _items.removeWhere((e) => _selected.contains(e.id));
      _selected.clear();
    });
    _snack('Deleted ${ids.length} image(s).');
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    for (final it in _items.where((e) => _selected.contains(e.id))) {
      final saveLoc = await getSaveLocation(
        suggestedName: _suggestName(it.url, it.productCode),
        acceptedTypeGroups: const [
          XTypeGroup(label: 'images', extensions: ['jpg', 'jpeg', 'png', 'webp', 'avif'])
        ],
      );
      if (saveLoc == null) continue;
      await widget.api.downloadTo(it.url, saveLoc.path);
    }
    _snack('Download completed.');
  }

  String _suggestName(String url, String code) {
    final idx = url.lastIndexOf('.');
    final ext = (idx != -1 && idx > url.lastIndexOf('/')) ? url.substring(idx + 1) : 'jpg';
    return '${code.replaceAll('/', '_')}.$ext';
  }

  Future<void> _copySelectedUrls() async {
    final urls = _items.where((e) => _selected.contains(e.id)).map((e) => e.url).join('\n');
    await Clipboard.setData(ClipboardData(text: urls));
    _snack('Copied ${_selected.length} URL(s) to clipboard.');
  }

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_items.map((e) => e.id));
      }
    });
  }

  void _invertSelection() {
    setState(() {
      final current = Set<String>.from(_selected);
      _selected
        ..clear()
        ..addAll(_items.map((e) => e.id).where((id) => !current.contains(id)));
    });
  }

  void _snack(String msg, {bool error = false}) {
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? cs.error : cs.primary,
        showCloseIcon: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.section.label),
        actions: [
          if (_selectMode) ...[
            IconButton(
              tooltip: 'Download selected',
              onPressed: _downloadSelected,
              icon: const Icon(Icons.download),
            ),
            IconButton(
              tooltip: 'Copy URLs',
              onPressed: _copySelectedUrls,
              icon: const Icon(Icons.copy_all),
            ),
            IconButton(
              tooltip: 'Delete selected',
              onPressed: _deleteSelected,
              icon: const Icon(Icons.delete_forever, color: Colors.redAccent),
            ),
            IconButton(
              tooltip: _allSelected ? 'Clear selection' : 'Select all',
              onPressed: _toggleAll,
              icon: Icon(_allSelected ? Icons.select_all_outlined : Icons.checklist),
            ),
            IconButton(
              tooltip: 'Invert selection',
              onPressed: _invertSelection,
              icon: const Icon(Icons.flip),
            ),
          ],
        ],
      ),
      body: _error != null
          ? Center(child: _PageError(message: _error!, onRetry: _init))
          : _loading && _items.isEmpty
          ? const _PageLoader()
          : RefreshIndicator(
        onRefresh: _init,
        child: LayoutBuilder(builder: (context, c) {
          int cols;
          final w = c.maxWidth;
          if (w >= 1500) cols = 6;
          else if (w >= 1200) cols = 5;
          else if (w >= 900) cols = 4;
          else if (w >= 650) cols = 3;
          else cols = 2;

          return GridView.builder(
            key: const PageStorageKey('full-grid'),
            controller: _sc,
            padding: const EdgeInsets.all(16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 5 / 4,
            ),
            itemCount: _items.length + ((_meta?.hasMore ?? false) ? 1 : 0),
            itemBuilder: (_, i) {
              if (i >= _items.length) {
                return const Center(child: CircularProgressIndicator());
              }
              final it = _items[i];
              final selected = _selected.contains(it.id);

              // Use different hero namespace on this page: 'full:'
              final heroTag = 'full:${it.id}';

              return Stack(
                children: [
                  Positioned.fill(
                    child: Material(
                      color: Theme.of(context).colorScheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => showDialog(
                          context: context,
                          builder: (_) => _DetailDialog(item: it, heroTag: heroTag),
                        ),
                        onLongPress: () => setState(() {
                          if (selected) {
                            _selected.remove(it.id);
                          } else {
                            _selected.add(it.id);
                          }
                        }),
                        child: Column(
                          children: [
                            Expanded(
                              child: Hero(
                                tag: heroTag,
                                child: Ink.image(
                                  image: NetworkImage(it.url),
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      it.productCode,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          if (selected) {
                            _selected.remove(it.id);
                          } else {
                            _selected.add(it.id);
                          }
                        });
                      },
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: selected
                            ? Colors.blue
                            : const Color.fromRGBO(0, 0, 0, 0.55),
                        child: Icon(
                          selected ? Icons.check : Icons.radio_button_unchecked,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        }),
      ),
    );
  }
}
