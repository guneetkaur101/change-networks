// working on edit functionality 
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/stock_model.dart';
import '../services/stock_service.dart';
import '../providers/auth_provider.dart';
import 'package:shimmer/shimmer.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'package:file_selector/file_selector.dart';
import 'package:open_file/open_file.dart';
import 'package:dotted_border/dotted_border.dart';

class StockListPage extends StatefulWidget {
  const StockListPage({Key? key}) : super(key: key);

  @override
  State<StockListPage> createState() => _StockListPageState();
}

class _StockListPageState extends State<StockListPage> {
  Future<List<StockProduct>>? futureProducts;
  List<StockProduct> allProducts = [];
  String selectedCategory = "All";
  String searchQuery = "";
  Timer? _debounce;

  // 🔹 NEW: filter state
  List<String> filterBrands = [];
  List<String> filterCategories = [];
  List<String> filterSeries = [];
  List<String> filterConditions = [];
  List<String> filterStock = [];

  // 🔹 NEW: column visibility state
  Map<String, bool> columnVisibility = {
    "#": true,
    "qty": true,
    "model": true,
    "price": true,
    "condition": true,
    "stock": true,
    "brand": true,
    "category": true,
    "series": true,
    "description": true,
    "remark": true,
    "action": true,
  };

StockProduct? editingProduct;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool selectionMode = false;
  Set<String> selectedProducts = {};

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void loadProducts(String cookie) {
    setState(() {
      futureProducts = StockService.getAllProducts(cookie).then((products) {
        allProducts = products;
        return products;
      });
    });
  }

  Future<void> exportToExcel(List<StockProduct> products) async {
    // 1. Create Excel workbook
    final workbook = xlsio.Workbook();
    final sheet = workbook.worksheets[0];

    // 2. Add headers
    final headers = [
      "Model No",
      "Brand",
      "Category",
      "Series",
      "Qty",
      "Price",
      "Condition",
      "Stock",
      "Description",
      "Remark"
    ];
    for (int i = 0; i < headers.length; i++) {
      sheet.getRangeByIndex(1, i + 1).setText(headers[i]);
    }

    // 3. Fill rows with stock data
    for (int i = 0; i < products.length; i++) {
      final p = products[i];
      final row = i + 2;
      // sheet.getRangeByIndex(row, 1).setText(p.id.toString());
      sheet.getRangeByIndex(row, 1).setText(p.modelNo);
      sheet.getRangeByIndex(row, 2).setText(p.brand);
      sheet.getRangeByIndex(row, 3).setText(p.category);
      sheet.getRangeByIndex(row, 4).setText(p.series);
      sheet.getRangeByIndex(row, 5).setNumber(p.qty * 1.0);

      final lvl1Str = p.lvl1?.toString() ?? '';
      final lvl1Value = double.tryParse(lvl1Str);
      if (lvl1Value != null) {
        sheet.getRangeByIndex(row, 6).setNumber(lvl1Value);
      } else {
        sheet.getRangeByIndex(row, 6).setText(lvl1Str);
      }

      sheet.getRangeByIndex(row, 7).setText(p.conditionStatus);
      sheet.getRangeByIndex(row, 8).setText(p.stockStatus);
      sheet.getRangeByIndex(row, 9).setText(p.description);
      sheet.getRangeByIndex(row, 10).setText(p.remark);
    }

    // 4. Save workbook to bytes
    final bytes = workbook.saveAsStream();
    workbook.dispose();

    // 5. Save file to Downloads with readable timestamp
    final dir = Directory('${Platform.environment['USERPROFILE']}\\Downloads');
    final now = DateTime.now();
    final formattedTime =
        '${now.year}-${_twoDigits(now.month)}-${_twoDigits(now.day)}_${_twoDigits(now.hour)}-${_twoDigits(now.minute)}-${_twoDigits(now.second)}';
    final filename = 'StockExport_$formattedTime.xlsx';
    final path = '${dir.path}/$filename';

    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);

    print("✅ File saved to: $path");
    // 7. Show custom animated toast
    if (mounted) {
      showSlidingToast(context, "Downloaded successfully", filePath: path);
    }
  }

// Helper function to format numbers
  String _twoDigits(int n) => n.toString().padLeft(2, '0');

  void showSlidingToast(BuildContext context, String message,
      {String? filePath}) {
    final overlay = Overlay.of(context);
    late OverlayEntry entry;
    final animationController = AnimationController(
      vsync: Navigator.of(context),
      duration: const Duration(milliseconds: 300),
    );

    final animation = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: animationController,
      curve: Curves.easeOut,
    ));

    entry = OverlayEntry(
      builder: (context) => Positioned(
        bottom: 20,
        right: 20,
        child: SlideTransition(
          position: animation,
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.blue.shade500,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 6)],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(message, style: const TextStyle(color: Colors.white)),
                  const SizedBox(width: 12),
                  if (filePath != null)
                    GestureDetector(
                      onTap: () async {
                        await OpenFile.open(filePath);
                        animationController
                            .reverse()
                            .then((_) => entry.remove());
                      },
                      child: const Icon(Icons.open_in_new,
                          color: Colors.white, size: 18),
                    ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      animationController.reverse().then((_) => entry.remove());
                    },
                    child:
                        const Icon(Icons.close, color: Colors.white, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    animationController.forward();

    Future.delayed(const Duration(seconds: 4), () {
      if (animationController.status == AnimationStatus.forward ||
          animationController.status == AnimationStatus.completed) {
        animationController.reverse().then((_) => entry.remove());
      }
    });
  }

  Future<void> showUploadDialog(BuildContext context) async {
    String? selectedFile;
    String? selectedOption;
    final authProvider = Provider.of<AuthProvider>(context, listen: false);

    // 🔹 Form key
    final _formKey = GlobalKey<FormState>();

    // Form controllers
    final modelNoCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final catCtrl = TextEditingController();
    final seriesCtrl = TextEditingController();
    final brandCtrl = TextEditingController();
    final exWorkCtrl = TextEditingController();
    final lvl1Ctrl = TextEditingController();
    final lvl2Ctrl = TextEditingController();
    final qtyCtrl = TextEditingController();
    final stockCtrl = TextEditingController();
    final condCtrl = TextEditingController();
    final remarkCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 420,
                padding: const EdgeInsets.all(20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ---------- Title ----------
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            selectedOption == null
                                ? "Add Product"
                                : selectedOption == "upload"
                                    ? "Upload File"
                                    : "Fill Form",
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          if (selectedOption != null)
                            IconButton(
                              icon: const Icon(Icons.arrow_back),
                              onPressed: () {
                                setState(() => selectedOption = null);
                              },
                            )
                        ],
                      ),
                      const SizedBox(height: 20),

                      // ---------- Step 1: Choose Option ----------
                      if (selectedOption == null) ...[
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 50),
                            backgroundColor: Colors.blue,
                          ),
                          icon: const Icon(Icons.cloud_upload,
                              color: Colors.white),
                          label: const Text("Upload File",
                              style: TextStyle(color: Colors.white)),
                          onPressed: () {
                            setState(() => selectedOption = "upload");
                          },
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 50),
                          ),
                          icon: const Icon(Icons.edit),
                          label: const Text("Fill Form"),
                          onPressed: () {
                            setState(() => selectedOption = "form");
                          },
                        ),
                      ],

                      // ---------- Step 2: Upload File ----------
                      if (selectedOption == "upload") ...[
                        GestureDetector(
                          onTap: () async {
                            FilePickerResult? result =
                                await FilePicker.platform.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: ['xlsx', 'xls', 'csv'],
                            );
                            if (result != null) {
                              setState(() {
                                selectedFile = result.files.single.path;
                              });
                            }
                          },
                          child: DottedBorder(
                            borderType: BorderType.RRect,
                            radius: const Radius.circular(12),
                            dashPattern: const [6, 3],
                            strokeWidth: 2,
                            color: Colors.blue,
                            child: Container(
                              width: double.infinity,
                              height: 150,
                              alignment: Alignment.center,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.cloud_upload,
                                      size: 50, color: Colors.blue),
                                  const SizedBox(height: 10),
                                  Text(
                                    selectedFile ??
                                        "Drag & drop or click to browse",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.grey.shade600,
                                        fontSize: 14),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],

                      // ---------- Step 2: Fill Form ----------
                      if (selectedOption == "form") ...[
                        Form(
                          key: _formKey,
                          child: Column(
                            children: [
                              TextField(
                                  controller: modelNoCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Model No")),
                              TextField(
                                  controller: descCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Description")),
                              TextField(
                                  controller: catCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Category")),
                              TextField(
                                  controller: seriesCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Series")),
                              TextField(
                                  controller: brandCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Brand")),
                              TextField(
                                  controller: exWorkCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "ExWork")),
                              TextField(
                                  controller: lvl1Ctrl,
                                  decoration:
                                      const InputDecoration(labelText: "Lvl1")),
                              TextField(
                                  controller: lvl2Ctrl,
                                  decoration:
                                      const InputDecoration(labelText: "Lvl2")),
                              TextField(
                                  controller: qtyCtrl,
                                  decoration:
                                      const InputDecoration(labelText: "Qty")),
                              TextField(
                                  controller: stockCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Stock Status")),
                              TextField(
                                  controller: condCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Condition Status")),
                              TextField(
                                  controller: remarkCtrl,
                                  decoration: const InputDecoration(
                                      labelText: "Remark")),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text("Cancel"),
                          ),
                          ElevatedButton(
                            onPressed: () async {
                              bool ok = false;

                              if (selectedOption == "upload" &&
                                  selectedFile != null) {
                                // Upload file
                                ok = await StockService.addOrUploadProduct(
                                  filePath: selectedFile!,
                                  cookie: authProvider.cookie!,
                                );
                              } else if (selectedOption == "form") {
                                if (_formKey.currentState!.validate()) {
                                  final product = {
                                    "modelNo": modelNoCtrl.text,
                                    "description": descCtrl.text,
                                    "category": catCtrl.text,
                                    "series": seriesCtrl.text,
                                    "brand": brandCtrl.text,
                                    "exWork":
                                        double.tryParse(exWorkCtrl.text) ?? 0,
                                    "lvl1": double.tryParse(lvl1Ctrl.text) ?? 0,
                                    "lvl2": double.tryParse(lvl2Ctrl.text) ?? 0,
                                    "qty": int.tryParse(qtyCtrl.text) ?? 0,
                                    "stockStatus": stockCtrl.text,
                                    "conditionStatus": condCtrl.text,
                                    "remark": remarkCtrl.text,
                                  };

                                  ok = await StockService.addOrUploadProduct(
                                    product: product,
                                    cookie: authProvider.cookie!,
                                  );
                                }
                              }

                              if (ok) {
                                // ✅ Clear controllers
                                modelNoCtrl.clear();
                                descCtrl.clear();
                                catCtrl.clear();
                                seriesCtrl.clear();
                                brandCtrl.clear();
                                exWorkCtrl.clear();
                                lvl1Ctrl.clear();
                                lvl2Ctrl.clear();
                                qtyCtrl.clear();
                                stockCtrl.clear();
                                condCtrl.clear();
                                remarkCtrl.clear();

                                Navigator.pop(context);
                                loadProducts(authProvider.cookie!);
                                showSlidingToast(
                                    context,
                                    selectedOption == "upload"
                                        ? "File uploaded successfully"
                                        : "Product added successfully");
                              } else {
                                showSlidingToast(
                                    context,
                                    selectedOption == "upload"
                                        ? "Upload failed"
                                        : "Failed to add product");
                              }
                            },
                            child: const Text("Submit"),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget buildShimmerRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      child: Row(
        children: [
          Expanded(flex: 1, child: shimmerBox(width: 20)),
          Expanded(flex: 1, child: shimmerBox(width: 30)),
          Expanded(flex: 3, child: shimmerBox(width: 80)),
          Expanded(flex: 2, child: shimmerBox(width: 60)),
          Expanded(flex: 2, child: shimmerBox(width: 80)),
          Expanded(flex: 2, child: shimmerBox(width: 60)),
          Expanded(flex: 2, child: shimmerBox(width: 70)),
          Expanded(flex: 2, child: shimmerBox(width: 70)),
          Expanded(flex: 2, child: shimmerBox(width: 70)),
          Expanded(flex: 4, child: shimmerBox(width: 100)),
          Expanded(flex: 3, child: shimmerBox(width: 100)),
          Expanded(flex: 2, child: shimmerBox(width: 60)),
        ],
      ),
    );
  }

  Widget shimmerBox({double width = double.infinity, double height = 24}) {
    return Shimmer.fromColors(
      baseColor: Colors.grey.shade300,
      highlightColor: Colors.grey.shade100,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.grey.shade300,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }

  List<StockProduct> getFilteredProducts() {
    List<StockProduct> filtered = allProducts;

    if (selectedCategory != "All") {
      filtered = filtered
          .where((item) =>
              item.category.toLowerCase() == selectedCategory.toLowerCase())
          .toList();
    }

    if (searchQuery.isNotEmpty) {
      filtered = filtered.where((item) {
        final q = searchQuery.toLowerCase();
        return item.modelNo.toLowerCase().contains(q) ||
            item.brand.toLowerCase().contains(q) ||
            item.category.toLowerCase().contains(q) ||
            item.series.toLowerCase().contains(q);
        // item.location.toLowerCase().contains(q);
      }).toList();
    }
// 🔹 Apply drawer filters
    if (filterBrands.isNotEmpty) {
      filtered = filtered.where((p) => filterBrands.contains(p.brand)).toList();
    }
    if (filterCategories.isNotEmpty) {
      filtered =
          filtered.where((p) => filterCategories.contains(p.category)).toList();
    }
    if (filterSeries.isNotEmpty) {
      filtered =
          filtered.where((p) => filterSeries.contains(p.series)).toList();
    }
    if (filterConditions.isNotEmpty) {
      filtered = filtered
          .where((p) => filterConditions.contains(p.conditionStatus))
          .toList();
    }
    if (filterStock.isNotEmpty) {
      filtered =
          filtered.where((p) => filterStock.contains(p.stockStatus)).toList();
    }
    return filtered;
  }

  bool get isFilterApplied {
    return filterBrands.isNotEmpty ||
        filterCategories.isNotEmpty ||
        filterSeries.isNotEmpty ||
        filterConditions.isNotEmpty ||
        filterStock.isNotEmpty;
  }

  Future<void> _deleteSelected() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    for (var productId in selectedProducts) {
      await StockService.deleteProduct(productId, authProvider.cookie!);
    }
    // reload products from backend
    loadProducts(authProvider.cookie!);

    setState(() {
      selectionMode = false;
      selectedProducts.clear();
    });
  }

  @override
  void initState() {
    super.initState();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    if (authProvider.isLoggedIn && authProvider.cookie != null) {
      loadProducts(authProvider.cookie!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);

    if (!authProvider.isLoggedIn) {
      return const Center(child: Text("Please login to view stock list"));
    }

    if (futureProducts == null && authProvider.cookie != null) {
      loadProducts(authProvider.cookie!);
    }

    return Scaffold(
      key: _scaffoldKey,
      endDrawer:editingProduct != null 
  ? EditDrawer(
      product: editingProduct!,
      onSave: (updatedProduct) {
        setState(() => editingProduct = null);
         Navigator.pop(context); 
      },
      onDelete: () {
        setState(() => editingProduct = null);
        Navigator.pop(context); 
      },
    )
  :
      FutureBuilder<List<StockProduct>>(
        future: futureProducts,
        builder: (context, snapshot) {
          final products = snapshot.hasData ? snapshot.data! : <StockProduct>[];
          return FilterDrawer(
            allProducts: products,
        onReset: () {
          setState(() {
            filterBrands.clear();
            filterCategories.clear();
            filterSeries.clear();
            filterConditions.clear();
            filterStock.clear();
          });
        },
        onSubmit: ({
          required List<String> brands,
          required List<String> categories,
          required List<String> series,
          required List<String> conditions,
          required List<String> stock,
        }) {
          setState(() {
            filterBrands = brands;
            filterCategories = categories;
            filterSeries = series;
            filterConditions = conditions;
            filterStock = stock;
          });
          Navigator.pop(context); // close drawer on Apply
        },
      );
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          /// Header with Search
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  "Stock List",
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                ),
                SizedBox(
                  width: 300,
                  child: TextField(
                    onChanged: (value) {
                      if (_debounce?.isActive ?? false) _debounce!.cancel();
                      _debounce = Timer(const Duration(milliseconds: 300), () {
                        setState(() => searchQuery = value);
                      });
                    },
                    controller: TextEditingController(text: searchQuery)
                      ..selection =
                          TextSelection.collapsed(offset: searchQuery.length),
                    decoration: InputDecoration(
                      prefixIcon: Padding(
                        padding: const EdgeInsets.all(
                            12.0), 
                        child: Image.asset(
                          'assets/icons/search.png',
                          height: 20,
                          width: 20,
                          color: Colors
                              .grey, 
                        ),
                      ),
                      suffixIcon: searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, color: Colors.grey),
                              onPressed: () {
                                setState(() => searchQuery = "");
                              },
                            )
                          : null,
                      hintText: "Search by model, brand...",
                      hintStyle: const TextStyle(color: Colors.grey),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Colors.grey),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: Colors.black, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          /// Category Filter Buttons + Action Buttons
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // 🔹 Buttons instead of chips--static
                Row(
                  children: [
                    for (var category in [
                      "All",
                      "Switch",
                      "Tools",
                      "Smartphone"
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ElevatedButton(
                          onPressed: () {
                            setState(() => selectedCategory = category);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: selectedCategory == category
                                ? Colors.blue
                                : Colors.transparent,
                            foregroundColor: selectedCategory == category
                                ? Colors.white
                                : Colors.blue,
                            elevation: 0,
                            side: const BorderSide(color: Colors.blue),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 8),
                          ).copyWith(
                            overlayColor:
                                MaterialStateProperty.all(Colors.transparent),
                            shadowColor:
                                MaterialStateProperty.all(Colors.transparent),
                          ),
                          child: Text(
                            category,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),

// 🔹 Action Buttons aligned right with spacing
                Row(
                  children: [
                    if (selectionMode) ...[
                      Text(
                        "${selectedProducts.length} selected",
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: 16),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text("Delete"),
                        onPressed: selectedProducts.isEmpty ? null :
                        () async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text("Delete ${selectedProducts.length} items?"),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text("Cancel")),
        TextButton(onPressed: () => Navigator.pop(context, true),
         style: TextButton.styleFrom(foregroundColor: Colors.red),
         child: Text("Delete")),
      ],
    ),
  );
  if (confirmed == true) _deleteSelected();
},
                
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            selectionMode = false;
                            selectedProducts.clear();
                          });
                        },
                        child: const Text("Cancel"),
                      ),
                    ] else ...[
                      IconButton(
                        icon: isFilterApplied
                            ? const Icon(Icons.clear,
                                color: Colors.red, size: 26)
                            : Image.asset('assets/icons/filter.png',
                                height: 24, width: 24, color: Colors.black87),
                        tooltip: isFilterApplied ? "Clear Filters" : "Filter",
                        onPressed: () {
                          if (isFilterApplied) {
                            // 🔹 Clear all filters
                            setState(() {
                              filterBrands.clear();
                              filterCategories.clear();
                              filterSeries.clear();
                              filterConditions.clear();
                              filterStock.clear();
                            });
                          } else {
                            // 🔹 Open filter drawer     
    setState(() => editingProduct = null); // Clear editingProduct and open filter drawer
                            _scaffoldKey.currentState!.openEndDrawer();
                          }
                        },
                      ),

                      PopupMenuButton<String>(
                        tooltip: "Adjust Columns",
                        icon: Image.asset(
                          'assets/icons/colu.png',
                          height: 24,
                          width: 24,
                          color: Colors.black87,
                        ),
                        offset: const Offset(0, 40), // dropdown below icon
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 250,
                          maxHeight: 400, 
                        ),

                        itemBuilder: (context) {
                          return [
                            // 🔹 Reset option
                            PopupMenuItem<String>(
                              enabled: false,
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    "Adjust Columns",
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      // ✅ Reset all columns to visible
                                      setState(() {
                                        columnVisibility
                                            .updateAll((key, value) => true);
                                      });
                                      Navigator.pop(context); 
                                    },
                                    child: const Text(
                                      "Reset",
                                      style: TextStyle(color: Colors.blue),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // const PopupMenuDivider(color: Colors.white24,),

                            // 🔹 Column checkboxes
                            ...columnVisibility.keys.map((col) {
                              return PopupMenuItem<String>(
                                value: col,
                                child: StatefulBuilder(
                                  builder: (context, setStatePopup) {
                                    return CheckboxListTile(
                                      title: Text(col.toUpperCase()),
                                      value: columnVisibility[col],
                                      onChanged: (val) {
                                        setStatePopup(() {
                                          columnVisibility[col] = val ?? true;
                                        });
                                        setState(() {}); // rebuild table
                                      },
                                    );
                                  },
                                ),
                              );
                            }).toList(),
                          ];
                        },
                      ),

                      // const SizedBox(width: 12),
                      // IconButton(
                      //   icon: Image.asset('assets/icons/colu.png',height: 24,
                      //        width: 24, color: Colors.black87),
                      //   tooltip: "Adjust Columns",
                      //   onPressed: () {},
                      // ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () {
                          showUploadDialog(context);
                        },
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                        ),
                        child: const Text("+ Add Stock"),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        onPressed: () async {
                          final products =
                              getFilteredProducts(); 
                          if (products.isNotEmpty) {
                            await exportToExcel(products);
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text("⚠ No data to export")),
                            );
                          }
                        },
                        icon: const Icon(Icons.download,
                            color: Colors.white, size: 18),
                        label: const Text(
                          "Download",
                          style: TextStyle(color: Colors.white, fontSize: 14),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          /// Table Header
          Container(
            color: Colors.grey[200],
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            child: Row(
              children: [
                if (columnVisibility["#"] ?? false)
                  Expanded(
                      flex: 1,
                      child: selectionMode
                          ? Checkbox(
                              value: selectedProducts.length ==
                                      allProducts.length &&
                                  allProducts.isNotEmpty,
                              onChanged: (val) {
                                setState(() {
                                  if (val == true) {
                                    selectedProducts =
                                        allProducts.map((p) => p.id).toSet();
                                  } else {
                                    selectedProducts.clear();
                                  }
                                });
                              },
                            )
                          : Text("#",
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["qty"]!)
                  const Expanded(
                      flex: 1,
                      child: Text("QTY",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["model"]!)
                  const Expanded(
                      flex: 3,
                      child: Text("MODEL",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["price"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("PRICE",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["condition"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("CONDITION",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["stock"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("STOCK",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["brand"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("BRAND",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["category"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("CATEGORY",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["series"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("SERIES",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["description"]!)
                  const Expanded(
                      flex: 4,
                      child: Text("DESCRIPTION",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["remark"]!)
                  const Expanded(
                      flex: 3,
                      child: Text("REMARK",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
                if (columnVisibility["action"]!)
                  const Expanded(
                      flex: 2,
                      child: Text("ACTION",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15))),
              ],
            ),
          ),

          /// Table Data
          Expanded(
            child: FutureBuilder<List<StockProduct>>(
              future: futureProducts,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return ListView.builder(
                    itemCount: 12,
                    itemBuilder: (context, index) => buildShimmerRow(),
                  );
                } else if (snapshot.hasError) {
                  return Center(child: Text("Error: ${snapshot.error}"));
                } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(child: Text("No products found"));
                }

                final products = getFilteredProducts();

                if (products.isEmpty) {
                  return const Center(child: Text("No matching products"));
                }

                return ListView.builder(
                  itemCount: products.length,
                  itemBuilder: (context, index) {
                    final item = products[index];
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        setState(() {
                          if (!selectionMode) {
                            selectionMode = true;
                            selectedProducts.add(item.id);
                          } else {
                            if (selectedProducts.contains(item.id)) {
                              selectedProducts.remove(item.id);
                              if (selectedProducts.isEmpty)
                                selectionMode = false;
                            } else {
                              selectedProducts.add(item.id);
                            }
                          }
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: selectedProducts.contains(item.id) 
                              ? Colors.grey.shade200
                              : null,
                        border: Border(
                              bottom: BorderSide(color: Colors.grey.shade300)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (columnVisibility["#"] ?? false)
                              Expanded(
                                  flex: 1,
                                  child:(selectionMode)
                                      ? Checkbox(
                                          value: selectedProducts
                                              .contains(item.id),
                                          onChanged: (val) {
                                            setState(() {
                                              if (val == true) {
                                                selectedProducts.add(item.id);
                                              } else {
                                                selectedProducts
                                                    .remove(item.id);
                                              }
                                            });5;
                                          },
                                        )
                                      : Text("${index + 1}",
                                          style:
                                              const TextStyle(fontSize: 14))),
                            if (columnVisibility["qty"]!)
                              Expanded(flex: 1, child: Text("${item.qty}")),
                            if (columnVisibility["model"]!)
                              Expanded(
                                  flex: 3,
                                  child:
                                  Text(item.modelNo,
                                      overflow: TextOverflow.ellipsis)),
                            if (columnVisibility["price"]!)
                              Expanded(
                                  flex: 2,
                                  child: Text("\$${item.lvl1}",
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w500,
                                          fontSize: 14))),
                            if (columnVisibility["condition"]!)
                              Expanded(
                                  flex: 2, child: Text(item.conditionStatus)),
                            if (columnVisibility["stock"]!)
                              Expanded(
                                flex: 2,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 12),
                                    child: MouseRegion(
                                      onEnter: (_) =>
                                          setState(() => item.isHovered = true),
                                      onExit: (_) => setState(
                                          () => item.isHovered = false),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: item.isHovered
                                              ? Colors.green.shade100
                                              : Colors.transparent,
                                          border:
                                              Border.all(color: Colors.green),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Center(
                                          child: Text(
                                            item.stockStatus,
                                            style: const TextStyle(
                                              color: Colors.green,
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (columnVisibility["brand"]!)
                              Expanded(flex: 2, child: Text(item.brand)),
                            if (columnVisibility["category"]!)
                              Expanded(flex: 2, child: Text(item.category)),
                            if (columnVisibility["series"]!)
                              Expanded(flex: 2, child: Text(item.series)),
                            if (columnVisibility["description"]!)
                              Expanded(flex: 4, child: Text(item.description)),
                            if (columnVisibility["remark"]!)
                              Expanded(flex: 3, child: Text(item.remark)),
                            // if (columnVisibility["action"]!)
                              // Expanded(
                              //   flex: 2,
                              //   child: Row(
                              //     children: [
                              //       IconButton(
                              //         iconSize: 18,
                              //         icon: const Icon(Icons.edit,
                              //             color: Colors.black),
                              //         onPressed: () {},
                              //       ),
                              //       IconButton(
                              //         iconSize: 18,
                              //         icon: const Icon(Icons.mail,
                              //             color: Colors.blue),
                              //         onPressed: () {},
                              //       ),
                              //       IconButton(
                              //         iconSize: 18,
                              //         icon: const Icon(Icons.share,
                              //             color: Colors.red),
                              //         onPressed: () {
                              //                            },
                              //       ),
                              //     ],
                              //   ),
                              // ),
                              if (columnVisibility["action"]!)
                                Flexible(
                                  flex: 2,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.start,
                                      children: [
                                        IconButton(
                                          iconSize: 18,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          icon: Image.asset(
                                            "assets/icons/edit.png",
                                            color: Colors.grey,
                                            width: 18,
                                            height: 18,
                                          ),
                                          tooltip: "Edit",
                                          onPressed: () {
                                             print("Edit button clicked for: ${item.modelNo}");
                                              setState(() => editingProduct = item);
                                              // print("editingProduct set to: ${editingProduct?.modelNo}");
                                             _scaffoldKey.currentState!.openEndDrawer();
                                             },
                                        ),
                                        const SizedBox(width: 6),
                                        IconButton(
                                          iconSize: 18,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          icon: Image.asset(
                                            "assets/icons/email.png",
                                            color: Colors.grey,
                                            width: 18,
                                            height: 18,
                                          ),
                                          tooltip: "Email",
                                          onPressed: () {},
                                        ),
                                        const SizedBox(width: 6),
                                        IconButton(
                                          iconSize: 18,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          icon: Image.asset(
                                            "assets/icons/share.png",
                                            color: Colors.grey,
                                            width: 18,
                                            height: 18,
                                          ),
                                          tooltip: "Share",
                                          onPressed: () {},
                                        ),
                                      ],
                                    ),
                                  // ),
                                ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class FilterDrawer extends StatefulWidget {
  final void Function({
    required List<String> brands,
    required List<String> categories,
    required List<String> series,
    required List<String> conditions,
    required List<String> stock,
  }) onSubmit;

  final VoidCallback onReset;
  final List<StockProduct> allProducts;

  const FilterDrawer({
    Key? key,
    required this.onReset,
    required this.onSubmit,
    required this.allProducts,
  }) : super(key: key);

  @override
  State<FilterDrawer> createState() => _FilterDrawerState();
}

class _FilterDrawerState extends State<FilterDrawer> {
  // ✅ Use lists for multi-selection
  List<String> selectedBrands = [];
  List<String> selectedCategories = [];
  List<String> selectedSeries = [];
  List<String> selectedConditions = [];
  List<String> selectedStock = [];

  @override
  Widget build(BuildContext context) {
    // 🔹 Extract unique values dynamically
    final brands = widget.allProducts
        .map((e) => e.brand)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final categories = widget.allProducts
        .map((e) => e.category)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final series = widget.allProducts
        .map((e) => e.series)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final conditions = widget.allProducts
        .map((e) => e.conditionStatus)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final stock = widget.allProducts
        .map((e) => e.stockStatus)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    return Drawer(
      width: 320,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              /// Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text("Filter",
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87)),
                  Row(
                    children: [
                      // 🔹 Clear All option (icon + text)
                      if (selectedBrands.isNotEmpty ||
                          selectedCategories.isNotEmpty ||
                          selectedSeries.isNotEmpty ||
                          selectedConditions.isNotEmpty ||
                          selectedStock.isNotEmpty)
                        TextButton.icon(
                          onPressed: () {
                            setState(() {
                              selectedBrands.clear();
                              selectedCategories.clear();
                              selectedSeries.clear();
                              selectedConditions.clear();
                              selectedStock.clear();
                            });
                            widget.onReset();
                          },
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.black54, size: 18),
                          label: const Text(
                            "Clear all",
                            style:
                                TextStyle(color: Colors.black87, fontSize: 14),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ],
              ),

              // const Divider(height: 1, thickness: 1,color: Colors.black12),

              /// Filters
              Expanded(
                child: ListView(
                  children: [
                    _buildChipGroup("Brand", brands, selectedBrands, (val) {
                      setState(() {
                        if (selectedBrands.contains(val)) {
                          selectedBrands.remove(val);
                        } else {
                          selectedBrands.add(val);
                        }
                      });
                    }),
                    _buildChipGroup("Category", categories, selectedCategories,
                        (val) {
                      setState(() {
                        if (selectedCategories.contains(val)) {
                          selectedCategories.remove(val);
                        } else {
                          selectedCategories.add(val);
                        }
                      });
                    }),
                    _buildChipGroup("Series", series, selectedSeries, (val) {
                      setState(() {
                        if (selectedSeries.contains(val)) {
                          selectedSeries.remove(val);
                        } else {
                          selectedSeries.add(val);
                        }
                      });
                    }),
                    _buildChipGroup("Condition", conditions, selectedConditions,
                        (val) {
                      setState(() {
                        if (selectedConditions.contains(val)) {
                          selectedConditions.remove(val);
                        } else {
                          selectedConditions.add(val);
                        }
                      });
                    }),
                    _buildChipGroup("Stock", stock, selectedStock, (val) {
                      setState(() {
                        if (selectedStock.contains(val)) {
                          selectedStock.remove(val);
                        } else {
                          selectedStock.add(val);
                        }
                      });
                    }),
                  ],
                ),
              ),

              /// Bottom Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton(
                    onPressed: () {
                      widget.onSubmit(
                        brands: selectedBrands,
                        categories: selectedCategories,
                        series: selectedSeries,
                        conditions: selectedConditions,
                        stock: selectedStock,
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text("Apply"),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChipGroup(String label, List<String> items,
      List<String> selected, ValueChanged<String> onSelect) {
    if (items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with bottom line
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.black54),
              ),
              const SizedBox(height: 6),
              const Divider(height: 1, thickness: 1, color: Colors.black38),
            ],
          ),
          const SizedBox(height: 10),

          // Options
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: items.map((item) {
              final isSelected = selected.contains(item);
              return GestureDetector(
                onTap: () => onSelect(item),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: isSelected ? Colors.black54 : Colors.grey.shade400,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    item,
                    style: TextStyle(
                      color: isSelected
                          ? Colors.grey.shade800
                          : Colors.grey.shade600,
                      // color: Colors.black26,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class EditDrawer extends StatefulWidget {
  final StockProduct product;
  final Function(StockProduct) onSave;
  final VoidCallback onDelete;

  const EditDrawer({
    Key? key,
    required this.product,
    required this.onSave,
    required this.onDelete,
  }) : super(key: key);

  @override
  State<EditDrawer> createState() => _EditDrawerState();
}

class _EditDrawerState extends State<EditDrawer> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController modelCtrl;
  late TextEditingController brandCtrl;
  late TextEditingController categoryCtrl;
  late TextEditingController seriesCtrl;
  late TextEditingController qtyCtrl;
  late TextEditingController priceCtrl;
  late TextEditingController conditionCtrl;
  late TextEditingController stockCtrl;
  late TextEditingController descCtrl;
  late TextEditingController remarkCtrl;

  @override
  void initState() {
    super.initState();
    modelCtrl = TextEditingController(text: widget.product.modelNo);
    brandCtrl = TextEditingController(text: widget.product.brand);
    categoryCtrl = TextEditingController(text: widget.product.category);
    seriesCtrl = TextEditingController(text: widget.product.series);
    qtyCtrl = TextEditingController(text: widget.product.qty.toString());
    priceCtrl = TextEditingController(text: widget.product.lvl1.toString());
    conditionCtrl = TextEditingController(text: widget.product.conditionStatus);
    stockCtrl = TextEditingController(text: widget.product.stockStatus);
    descCtrl = TextEditingController(text: widget.product.description);
    remarkCtrl = TextEditingController(text: widget.product.remark);
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      width: 400,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text("Edit Product", 
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.black87)),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(),
              
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    children: [
                      TextFormField(
                        controller: modelCtrl,
                        decoration: const InputDecoration(labelText: "Model No"),
                        validator: (val) => val?.isEmpty == true ? "Required" : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: brandCtrl,
                        decoration: const InputDecoration(labelText: "Brand"),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: categoryCtrl,
                        decoration: const InputDecoration(labelText: "Category"),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: seriesCtrl,
                        decoration: const InputDecoration(labelText: "Series"),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: qtyCtrl,
                        decoration: const InputDecoration(labelText: "Quantity"),
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: priceCtrl,
                        decoration: const InputDecoration(labelText: "Price"),
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: conditionCtrl,
                        decoration: const InputDecoration(labelText: "Condition"),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: stockCtrl,
                        decoration: const InputDecoration(labelText: "Stock Status"),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: descCtrl,
                        decoration: const InputDecoration(labelText: "Description"),
                        maxLines: 3,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: remarkCtrl,
                        decoration: const InputDecoration(labelText: "Remark"),
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
              ),
              
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text("Delete Product?"),
                          content: const Text("This action cannot be undone."),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text("Cancel"),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              style: TextButton.styleFrom(foregroundColor: Colors.red),
                              child: const Text("Delete"),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        widget.onDelete();
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.delete, color: Colors.red),
                    label: const Text("Delete", style: TextStyle(color: Colors.red)),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("Cancel"),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () {
                      if (_formKey.currentState!.validate()) {
                        final updatedProduct = StockProduct(
                          id: widget.product.id,
                          modelNo: modelCtrl.text,
                          brand: brandCtrl.text,
                          category: categoryCtrl.text,
                          series: seriesCtrl.text,
                          qty: int.tryParse(qtyCtrl.text) ?? 0,
                          lvl1: double.tryParse(priceCtrl.text) ?? 0,
                          conditionStatus: conditionCtrl.text,
                          stockStatus: stockCtrl.text,
                          description: descCtrl.text,
                          remark: remarkCtrl.text,
                          exWork: widget.product.exWork,
                          lvl2: widget.product.lvl2,
                        );
                        
                        widget.onSave(updatedProduct);
                        Navigator.pop(context);
                      }
                    },
                    child: const Text("Save"),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    modelCtrl.dispose();
    brandCtrl.dispose();
    categoryCtrl.dispose();
    seriesCtrl.dispose();
    qtyCtrl.dispose();
    priceCtrl.dispose();
    conditionCtrl.dispose();
    stockCtrl.dispose();
    descCtrl.dispose();
    remarkCtrl.dispose();
    super.dispose();
  }
}
