//all structure changed
import 'package:flutter/material.dart';
import '../models/product_detail.dart';
import '../models/top_search_model.dart';
import '../services/GplPaginatedApi.dart';
import '../services/api_service.dart';
import '../services/effective_date_service.dart';
import '../services/productdetailApi.dart';
import 'package:shimmer/shimmer.dart';

class CiscoGplPage extends StatefulWidget {
  const CiscoGplPage({Key? key}) : super(key: key);

  @override
  State<CiscoGplPage> createState() => _CiscoGplPageState();
}

class _CiscoGplPageState extends State<CiscoGplPage> {
  int _selectedIndex = 0;
  String? _formattedDate;
  TextEditingController _searchController = TextEditingController();

  // Data variables
  List<TopSearchProduct> topSearchList = [];
  List<ProductDetail> gplSearchList = [];


  bool _isLoadingProducts = false;
  bool _isLoadingDate = true;

  // Bulk search toggle
  bool _isBulkSearch = false;
  bool _isHovered = false;
  bool _isPressed = false;


  // Selected products for bulk search
  Set<String> selectedTopSearch = {};
  Set<String> selectedGplSearch = {};

  @override
  void initState() {
    super.initState();
    fetchEffectiveDate();
    fetchTopSearch();

    _searchController.addListener(() {
      setState(() {});
    });
  }

  Future<void> fetchEffectiveDate() async {
    final response = await EffectiveDateApiService.fetchEffectiveDate();
    if (response != null) {
      final parsedDate = DateTime.tryParse(response.effectiveDate);
      if (parsedDate != null) {
        setState(() {
          _formattedDate =
          "${_monthAbbr(parsedDate.month)} ${parsedDate.day}, ${parsedDate.year}";
          _isLoadingDate = false;
        });
      }
    } else {
      setState(() {
        _formattedDate = "Unavailable";
        _isLoadingDate = false;
      });
    }
  }

  String _monthAbbr(int month) {
    const months = [
      "",
      "Jan",
      "Feb",
      "Mar",
      "Apr",
      "May",
      "Jun",
      "Jul",
      "Aug",
      "Sep",
      "Oct",
      "Nov",
      "Dec"
    ];
    return months[month];
  }

  Future<void> fetchTopSearch() async {
    try {
      final data = await ApiService.fetchTopSearchProducts();
      setState(() {
        topSearchList = data;
      });
    } catch (_) {}
  }

  Future<void> onSearch(String query) async {
    if (_selectedIndex == 0 || query.isEmpty) return;

    setState(() => _isLoadingProducts = true);

    final codes = query.split(',').map((e) => e.trim()).toList();

    if (_selectedIndex == 1) {
      gplSearchList = [];
      for (var code in codes) {
        final results = await GplPaginatedApi.fetchFilteredProducts(code);
        gplSearchList.addAll(results);
      }
    }
    // else if (_selectedIndex == 2) {
    //   productSearchList = [];
    //   for (var code in codes) {
    //     final results = await GplPaginatedApi.fetchFilteredProducts(code);
    //     productSearchList.addAll(results);
    //   }
    // }

    setState(() => _isLoadingProducts = false);
  }

  void _onSearchChanged(String query) async {
    if (query.isEmpty) {
      setState(() {
        gplSearchList.clear();
        // productSearchList.clear();
        selectedTopSearch.clear();
        selectedGplSearch.clear();
        // selectedProductSearch.clear();
        _isLoadingProducts = false;
      });
      if (_selectedIndex == 0) fetchTopSearch();
      return;
    }

    setState(() => _isLoadingProducts = true);

    if (_selectedIndex == 0) {
      final allTop = await ApiService.fetchTopSearchProducts();
      setState(() {
        topSearchList = allTop
            .where((p) =>
            p.procCode.toLowerCase().startsWith(query.toLowerCase()))
            .toList();
        _isLoadingProducts = false;
      });
    } else {
      await onSearch(query);
    }
  }

  String _formatDate(String? dateString) {
    if (dateString == null || dateString.isEmpty) return 'N/A';
    try {
      final date = DateTime.parse(dateString);
      return "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
    } catch (e) {
      return 'Invalid Date';
    }
  }


  Widget _buildNavBar() {
    final tabs = ["Top Search", "GPL Search"];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Left side tabs
        Row(
          children: List.generate(tabs.length, (index) {
            final isSelected = _selectedIndex == index;
            return GestureDetector(
              onTap: () {
                setState(() {
                  _selectedIndex = index;
                  gplSearchList.clear();
                  _isLoadingProducts = false;
                  _searchController.clear();
                  selectedTopSearch.clear();
                  selectedGplSearch.clear();
                  if (_selectedIndex == 0) fetchTopSearch();
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isSelected ? Colors.blue : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Text(
                  tabs[index],
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected ? Colors.blue : Colors.black,
                  ),
                ),
              ),
            );
          }),
        ),


        // Right side bulk search button

        if (_isBulkSearch)
          MouseRegion(
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: GestureDetector(
              onTapDown: (_) => setState(() => _isPressed = true),
              onTapUp: (_) => setState(() => _isPressed = false),
              onTapCancel: () => setState(() => _isPressed = false),
              child: AnimatedScale(
                scale: _isPressed ? 0.95 : 1.0, // shrink a bit on press
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: _isHovered
                          ? [Colors.blue.shade800, Colors.blue.shade900] // darker on hover
                          : [Colors.blue.shade400, Colors.blue.shade800], // normal gradient
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      setState(() {
                        _selectedIndex = 1; // Navigate to GPL Search
                      });
                      await onSearch(_searchController.text);
                    },
                    icon: const Icon(Icons.playlist_add_check, size: 18, color: Colors.white),
                    label: const Text("Bulk Search", style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTopSearchTable() {
    // Show shimmer while fetching top search
    if (_isLoadingProducts || topSearchList.isEmpty) {
      return _buildShimmerTable(isGPL: false); // false = top search table
    }

    return Column(
      children: [
        // Header Row
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: const [
              Expanded(flex: 1, child: Text("Rank", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 3, child: Text("Product Code", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 3, child: Text("Search Frequency", style: TextStyle(fontWeight: FontWeight.bold))),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // Rows
        ...topSearchList.asMap().entries.map((entry) {
          int index = entry.key;
          final product = entry.value;

          return InkWell(
            onTap: () async {
              if (_isBulkSearch) {
                setState(() {
                  if (selectedTopSearch.contains(product.procCode)) {
                    selectedTopSearch.remove(product.procCode);
                  } else {
                    selectedTopSearch.add(product.procCode);
                  }
                  _searchController.text = selectedTopSearch.join(", ");
                });
              } else {
                setState(() => _selectedIndex = 1);
                _searchController.text = product.procCode;
                await onSearch(product.procCode);
              }
            },
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(
                  color: selectedTopSearch.contains(product.procCode)
                      ? Colors.blue
                      : Colors.grey.shade300,
                ),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(flex: 1, child: Text("${index + 1}", style: const TextStyle(fontSize: 14))),
                  Expanded(flex: 3, child: Text(product.procCode, style: const TextStyle(fontSize: 14))),
                  Expanded(flex: 3, child: Text(product.searchFrequency.toString(), style: const TextStyle(fontSize: 14))),
                ],
              ),
            ),
          );
        }).toList(),
      ],
    );
  }

    /// Reusable shimmer box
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
  Widget _buildShimmerTable({bool isGPL = true}) {
    // Define columns based on context
    final headers = isGPL
        ? ["Product Code", "Description", "GPL (\$)", "EOS", "Get Quote"]
        : ["Rank", "Product Code", "Search Frequency"];

    final flexValues = isGPL ? [2, 4, 2, 2, 2] : [1, 3, 3];

    return Column(
      children: [
        // Header shimmer
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: List.generate(headers.length, (i) {
              return Expanded(
                flex: flexValues[i],
                child: Text(
                  headers[i],
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 6),

        // Shimmer rows
        ...List.generate(6, (rowIndex) {
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Row(
              children: List.generate(headers.length, (i) {
                return Expanded(
                  flex: flexValues[i],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: shimmerBox(height: 14), // 👈 moving shimmer
                  ),
                );
              }),
            ),
          );
        }
        ),
      ],
    );
  }

  Widget _buildProductTable(List<ProductDetail> products, {bool isGPL = true}) {
    if (_isLoadingProducts) {
      return _buildShimmerTable(isGPL: isGPL);
    }
    if (products.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text("Search product code in search bar."),
      );
    }

    return Column(
      children: [
        // Header Row
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: const [
              Expanded(flex: 2, child: Text("Product Code", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 4, child: Text("Description", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 2, child: Text("GPL (\$)", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 2, child: Text("EOS", style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 2, child: Text("Get Quote", style: TextStyle(fontWeight: FontWeight.bold))),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // Product Rows
        ...products.map((p) {
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey.shade300),
              borderRadius: BorderRadius.circular(6),
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withOpacity(0.05),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                )
              ],
            ),
            child: Row(
              children: [
                Expanded(flex: 2, child: Text(p.procCode, style: const TextStyle(fontSize: 14))),
                Expanded(flex: 4, child: Text(p.proDesc, style: const TextStyle(fontSize: 14))),
                Expanded(flex: 2, child: Text("\$${p.price.toStringAsFixed(2)}", style: const TextStyle(fontSize: 14,fontWeight:FontWeight.bold ))),
                Expanded(flex: 2, child: Text(_formatDate(p.eos), style: const TextStyle(fontSize: 14))),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: () {},
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    ),
                    child: const Text("Get Quote", style: TextStyle(fontSize: 12, color: Colors.white)),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header + Search bar + Bulk toggle
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text("Cisco Price List",
                      style:
                      TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                  SizedBox(
                    width: 400,
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: _onSearchChanged,
                            onSubmitted: (val) async {
                              if (_isBulkSearch) {
                                setState(() {
                                  _selectedIndex = 1; // jump to GPL Search
                                });
                                await onSearch(_searchController.text);
                              } else {
                                await onSearch(val);
                              }
                            },
                            decoration: InputDecoration(
                              hintText: "Enter product code...",
                              hintStyle: const TextStyle(color: Colors.grey),
                              prefixIcon: const Icon(Icons.search,color:Colors.grey),
                              suffixIcon: _searchController.text.isNotEmpty
                                  ? IconButton(
                                icon: const Icon(Icons.clear,color: Colors.grey),
                                onPressed: () {
                                  setState(() {
                                    _searchController.clear();
                                    _onSearchChanged('');
                                    _selectedIndex = 0;
                                    fetchTopSearch();
                                    selectedTopSearch.clear();
                                    selectedGplSearch.clear();
                                    // selectedProductSearch.clear();
                                    gplSearchList.clear();
                                    // productSearchList.clear();
                                  });
                                },
                              )
                                  : null,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Colors.grey), // ✅ grey border
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Colors.black, width: 1.5), // ✅ grey border when active
                              ),
                              contentPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              "Bulk Search",
                              style:
                              TextStyle(fontSize: 12, color: Colors.black54),
                            ),
                            Switch(
                              value: _isBulkSearch,
                              onChanged: (val) async {
                                setState(() {
                                  _isBulkSearch = val;
                                  selectedTopSearch.clear();
                                  selectedGplSearch.clear();
                                  // selectedProductSearch.clear();
                                  _searchController.clear();
                                  gplSearchList.clear();
                                  // productSearchList.clear();
                                  if (_isBulkSearch && _selectedIndex != 0) {
                                    _selectedIndex = 1;
                                  } else if (!_isBulkSearch) {
                                    _selectedIndex = 0;
                                    fetchTopSearch();
                                  }
                                });
                              },
                              activeColor: Colors.black,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _isLoadingDate
                    ? 'Effective: Loading...'
                    : 'Effective: ${_formattedDate ?? "Unavailable"}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 16),
              _buildNavBar(),
              const Divider(
                color: Colors.grey, // 👈 change divider color
                  ),
              Expanded(
                child: SingleChildScrollView(
                  child: _selectedIndex == 0
                      ? _buildTopSearchTable()
                      // : _selectedIndex == 1
                      // ?
                  :_buildProductTable(gplSearchList, isGPL: true)
                      // : _buildProductTable(productSearchList, isGPL: false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


