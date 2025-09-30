import 'package:flutter/material.dart';
import 'package:change_user/products%20List/filter_dialog.dart';

import 'Products_model.dart';
import 'product_repository.dart';
import 'product_form_dialog.dart';
import 'product_table.dart';
import 'upload_excel_dialog.dart';

class ProductListScreen extends StatefulWidget {
  const ProductListScreen({super.key});

  @override
  State<ProductListScreen> createState() => _ProductListScreenState();
}

class _ProductListScreenState extends State<ProductListScreen>
    with TickerProviderStateMixin {
  final ProductRepository _repo = ProductRepository();
  final GlobalKey _filterBtnKey = GlobalKey();

  List<Product> _products = [];
  List<Product> _filteredProducts = [];
  bool _isLoading = true;
  bool _isSoftRefreshing = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // 1) Load cached data immediately for instant UX
    final cached = await _repo.loadCache();
    if (mounted) {
      setState(() {
        _products = cached;
        _filteredProducts = cached;
        _isLoading = cached.isEmpty; // show spinner only if we have nothing
      });
    }
    // 2) Refresh in background (don’t block UI)
    _softRefresh();
  }

  Future<void> _softRefresh() async {
    if (_isSoftRefreshing) return;
    _isSoftRefreshing = true;
    try {
      final fresh = await _repo.fetchAllPaged();
      if (mounted) {
        setState(() {
          _products = fresh;
          _filteredProducts = fresh;
          _isLoading = false;
        });
      }
      // persist fresh data
      await _repo.saveCache(fresh);
    } finally {
      _isSoftRefreshing = false;
    }
  }

  /// Anchored popover for filter
  Future<T?> _showAnchoredPopover<T>({
    required GlobalKey anchorKey,
    required Widget child,
    Alignment alignment = Alignment.topRight,
  }) {
    final ctx = anchorKey.currentContext;
    if (ctx == null) return Future.value();

    final renderBox = ctx.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(ctx)?.context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlay == null) return Future.value();

    final origin = renderBox.localToGlobal(Offset.zero, ancestor: overlay);
    final size = renderBox.size;
    final anchorRect = Rect.fromLTWH(origin.dx, origin.dy, size.width, size.height);

    final top = anchorRect.bottom + 8;
    final right = overlay.size.width - anchorRect.right;

    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Filter',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, anim1, anim2) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                behavior: HitTestBehavior.translucent,
              ),
            ),
            Positioned(
              top: top,
              right: right,
              child: _PopoverAnimated(
                alignment: alignment,
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }

  /// Slide from bottom to center dialog (used for Add/Edit)
  Future<T?> _showSlideDialog<T>({required Widget child}) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dialog',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (context, a1, a2) => SafeArea(child: Center(child: child)),
      transitionBuilder: (context, animation, secondary, widgetChild) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.25),
              end: Offset.zero,
            ).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.98, end: 1.0).animate(curved),
              child: widgetChild,
            ),
          ),
        );
      },
    );
  }

  void _openFilterDialog() async {
    final result = await _showAnchoredPopover<List<Product>>(
      anchorKey: _filterBtnKey,
      child: FilterDialog(products: _products),
      alignment: Alignment.topRight,
    );
    if (result != null) {
      setState(() => _filteredProducts = result);
    }
  }

  void _openUploadDialog() async {
    final result = await showDialog(
      context: context,
      builder: (_) => const UploadExcelDialog(),
    );
    if (result == true) _softRefresh(); // background refresh after upload
  }

  // ---------- Optimistic flows with persistence ----------
  Future<void> _openAddProductDialog() async {
    final saved = await _showSlideDialog<Product>(child: const ProductFormDialog());
    if (saved != null) {
      // Optimistic add
      setState(() {
        _products = [saved, ..._products];
        _filteredProducts = _products;
      });
      // Persist immediately
      await _repo.saveCache(_products);
      // Background sync
      _softRefresh();
    }
  }

  Future<void> _openEditProductDialog(Product original) async {
    final saved = await _showSlideDialog<Product>(child: ProductFormDialog(product: original));
    if (saved != null) {
      // Optimistic edit
      setState(() {
        _products = _products.map((p) => p.id == saved.id ? saved : p).toList();
        _filteredProducts = _products;
      });
      await _repo.saveCache(_products);
      _softRefresh();
    }
  }

  Future<void> _deleteProduct(Product p) async {
    // Optimistic delete
    final backupIndex = _products.indexWhere((e) => e.id == p.id);
    final backup = backupIndex >= 0 ? _products[backupIndex] : null;

    setState(() {
      _products = _products.where((e) => e.id != p.id).toList();
      _filteredProducts = _products;
    });
    await _repo.saveCache(_products);

    try {
      await _repo.delete(p.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Deleted')),
        );
      }
      _softRefresh();
    } catch (e) {
      // Rollback on failure
      if (backup != null) {
        setState(() {
          _products = [..._products]..insert(backupIndex, backup);
          _filteredProducts = _products;
        });
        await _repo.saveCache(_products);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: $e')),
        );
      }
    }
  }
  // -------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Product List"),
        actions: [
          IconButton(
            key: _filterBtnKey, // anchor point
            icon: const Icon(Icons.filter_list),
            onPressed: _openFilterDialog,
            tooltip: "Filter",
          ),
          IconButton(
            icon: const Icon(Icons.upload_file),
            onPressed: _openUploadDialog,
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _openAddProductDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ProductTable(
        allProducts: _filteredProducts,
        onEdit: _openEditProductDialog,
        onDelete: _deleteProduct,
        onRefresh: _softRefresh, // background refresh only
      ),
    );
  }
}

/// Animates popover scale+fade from a given alignment
class _PopoverAnimated extends StatefulWidget {
  final Alignment alignment;
  final Widget child;
  const _PopoverAnimated({required this.alignment, required this.child});

  @override
  State<_PopoverAnimated> createState() => _PopoverAnimatedState();
}

class _PopoverAnimatedState extends State<_PopoverAnimated>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
  AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..forward();
  late final Animation<double> _fade =
  CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
  late final Animation<double> _scale =
  Tween(begin: 0.92, end: 1.0).animate(_fade);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: ScaleTransition(
        scale: _scale,
        alignment: widget.alignment,
        child: widget.child,
      ),
    );
  }
}
