import 'package:flutter/material.dart';

import 'Products_model.dart';


/// A compact popover-style filter panel. It returns the filtered list via
/// Navigator.pop(context, List<Product>).
class FilterDialog extends StatefulWidget {
  final List<Product> products;
  const FilterDialog({super.key, required this.products});

  @override
  State<FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<FilterDialog> {
  String? _selectedStock;
  String? _selectedCondition;
  String? _selectedCategory;
  String? _selectedBrand;
  String? _selectedOutOfStock;

  final List<String> stockOptions = ['In Stock', 'Out of Stock'];
  final List<String> conditionOptions = ['New', 'Used', 'Refurbished'];
  final List<String> brandOptions = ['Cisco', 'COMMANDO', 'DrillMaster'];
  final List<String> categoryOptions = ['Switches', 'Routers', 'Gateways'];
  final List<String> outOfStockOptions = ['Yes', 'No'];

  void _applyFilter() {
    List<Product> filtered = widget.products;

    if (_selectedStock != null) {
      filtered = filtered.where((p) => p.stockStatus == _selectedStock).toList();
    }
    if (_selectedCondition != null) {
      filtered = filtered.where((p) => p.conditionStatus == _selectedCondition).toList();
    }
    if (_selectedCategory != null) {
      filtered = filtered.where((p) => p.category == _selectedCategory).toList();
    }
    if (_selectedBrand != null) {
      filtered = filtered.where((p) => p.brand == _selectedBrand).toList();
    }
    if (_selectedOutOfStock != null) {
      filtered = _selectedOutOfStock == 'Yes'
          ? filtered.where((p) => p.qty == 0).toList()
          : filtered.where((p) => p.qty > 0).toList();
    }

    Navigator.pop(context, filtered);
  }

  Widget _dd(String label, String? value, List<String> items, Function(String?) onChanged) {
    return SizedBox(
      width: 260,
      child: DropdownButtonFormField<String>(
        value: value,
        items: items.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: onChanged,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // A compact card with content that scrolls if needed.
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(
          minWidth: 420,
          maxWidth: 560,
          // keep height modest so it feels like a popover
          maxHeight: 420,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(blurRadius: 16, color: Colors.black26)],
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Row(
              children: [
                const Expanded(
                  child: Text("Filter Products",
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: "Close",
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const Divider(height: 1),

            // Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _dd("Stock", _selectedStock, stockOptions,
                            (v) => setState(() => _selectedStock = v)),
                    _dd("Condition", _selectedCondition, conditionOptions,
                            (v) => setState(() => _selectedCondition = v)),
                    _dd("Category", _selectedCategory, categoryOptions,
                            (v) => setState(() => _selectedCategory = v)),
                    _dd("Brand", _selectedBrand, brandOptions,
                            (v) => setState(() => _selectedBrand = v)),
                    _dd("Out of Stock?", _selectedOutOfStock, outOfStockOptions,
                            (v) => setState(() => _selectedOutOfStock = v)),
                  ],
                ),
              ),
            ),

            // Actions
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
                const SizedBox(width: 8),
                FilledButton(onPressed: _applyFilter, child: const Text("Apply")),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
