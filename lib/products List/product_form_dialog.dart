// lib/products List/product_form_dialog.dart
import 'package:flutter/material.dart';

import 'Products_model.dart';
import 'api_new.dart';
import 'navigator_utils.dart';

class ProductFormDialog extends StatelessWidget {
  final Product? product;
  const ProductFormDialog({super.key, this.product});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ProductFormContent(
        product: product,
        onSavedSuccess: (saved) => popAfterFrame(context, saved), // SAFE POP
        onCancel: () => popAfterFrame(context, null),             // SAFE POP
      ),
    );
  }
}

/// Reusable form body so it can be shown inside a custom-animated dialog
class ProductFormContent extends StatefulWidget {
  final Product? product;
  final void Function(Product saved)? onSavedSuccess;
  final VoidCallback? onCancel;

  const ProductFormContent({
    super.key,
    this.product,
    this.onSavedSuccess,
    this.onCancel,
  });

  @override
  State<ProductFormContent> createState() => _ProductFormContentState();
}

class _ProductFormContentState extends State<ProductFormContent> {
  final _formKey = GlobalKey<FormState>();
  final ApiService _apiService = ApiService();

  late TextEditingController _modelNoController;
  late TextEditingController _descriptionController;
  late TextEditingController _remarkController;
  late TextEditingController _qtyController;
  late TextEditingController _exWorkController;
  late TextEditingController _lvl1Controller;
  late TextEditingController _lvl2Controller;

  String? _selectedBrand;
  String? _selectedStockStatus;
  String? _selectedCondition;
  String? _selectedCategory;
  String? _selectedSeries;

  final List<String> _brands = ['Cisco', 'Dell', 'HP', 'Lenovo', 'Other'];
  final List<String> _stockStatuses = ['In Stock', 'Out of Stock'];
  final List<String> _conditions = ['New', 'Used', 'Refurbished'];
  final List<String> _categories = ['Switch', 'Router', 'Firewall', 'AP', 'Other'];
  final List<String> _series = ['2900', '3900', 'Catalyst', 'Other'];

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _modelNoController = TextEditingController(text: p?.modelNo ?? '');
    _descriptionController = TextEditingController(text: p?.description ?? '');
    _remarkController = TextEditingController(text: p?.remark ?? '');
    _qtyController = TextEditingController(text: (p?.qty ?? '').toString());
    _exWorkController = TextEditingController(text: p?.exWork ?? '');
    _lvl1Controller = TextEditingController(text: p?.price.lvl1?.toString() ?? '');
    _lvl2Controller = TextEditingController(text: p?.price.lvl2?.toString() ?? '');

    _selectedBrand = p?.brand;
    _selectedStockStatus = p?.stockStatus;
    _selectedCondition = p?.conditionStatus;
    _selectedCategory = p?.category;
    _selectedSeries = p?.series;
  }

  @override
  void dispose() {
    _modelNoController.dispose();
    _descriptionController.dispose();
    _remarkController.dispose();
    _qtyController.dispose();
    _exWorkController.dispose();
    _lvl1Controller.dispose();
    _lvl2Controller.dispose();
    super.dispose();
  }

  Future<void> _saveProduct() async {
    if (_formKey.currentState?.validate() != true) return;

    final product = Product(
      id: widget.product?.id ?? '',
      modelNo: _modelNoController.text,
      description: _descriptionController.text,
      qty: int.tryParse(_qtyController.text) ?? 0,
      exWork: _exWorkController.text,
      remark: _remarkController.text,
      brand: _selectedBrand ?? '',
      stockStatus: _selectedStockStatus ?? '',
      conditionStatus: _selectedCondition ?? '',
      category: _selectedCategory ?? '',
      series: _selectedSeries ?? '',
      price: Price(
        lvl1: int.tryParse(_lvl1Controller.text),
        lvl2: int.tryParse(_lvl2Controller.text),
      ),
    );

    try {
      if (widget.product == null) {
        await _apiService.addProduct(product);
      } else {
        await _apiService.updateProduct(product);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved successfully')),
        );
      }
      widget.onSavedSuccess?.call(product); // NO Navigator.pop here
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  Widget _buildDropdown(
      String label,
      String? selectedValue,
      List<String> baseItems,
      void Function(String?) onChanged,
      ) {
    final items = {
      if (selectedValue != null && selectedValue.isNotEmpty) selectedValue,
      ...baseItems
    }.toSet().toList();

    return DropdownButtonFormField<String>(
      value: selectedValue?.isNotEmpty == true ? selectedValue : null,
      decoration: const InputDecoration(
        labelText: '',
        border: OutlineInputBorder(),
      ).copyWith(labelText: label),
      items: items.map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
      onChanged: onChanged,
      validator: (val) => val == null || val.isEmpty ? 'Select $label' : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOut,
      width: 900,
      padding: const EdgeInsets.all(24),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Product Details",
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),

              // Row 1
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextFormField(
                      controller: _modelNoController,
                      decoration: const InputDecoration(labelText: 'Model No', border: OutlineInputBorder()),
                      validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                    ),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: TextFormField(
                      controller: _descriptionController,
                      decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: TextFormField(
                      controller: _qtyController,
                      decoration: const InputDecoration(labelText: 'Quantity', border: OutlineInputBorder()),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Row 2
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextFormField(
                      controller: _exWorkController,
                      decoration: const InputDecoration(labelText: 'ExWork', border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: _buildDropdown("Brand", _selectedBrand, _brands, (val) => setState(() => _selectedBrand = val)),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: _buildDropdown("Stock Status", _selectedStockStatus, _stockStatuses, (val) => setState(() => _selectedStockStatus = val)),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Row 3
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: _buildDropdown("Condition", _selectedCondition, _conditions, (val) => setState(() => _selectedCondition = val)),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: _buildDropdown("Category", _selectedCategory, _categories, (val) => setState(() => _selectedCategory = val)),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: _buildDropdown("Series", _selectedSeries, _series, (val) => setState(() => _selectedSeries = val)),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Row 4
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextFormField(
                      controller: _lvl1Controller,
                      decoration: const InputDecoration(labelText: 'L1 Price', border: OutlineInputBorder()),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 20),
                  Flexible(
                    child: TextFormField(
                      controller: _lvl2Controller,
                      decoration: const InputDecoration(labelText: 'L2 Price', border: OutlineInputBorder()),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Remark
              SizedBox(
                width: double.infinity,
                child: TextFormField(
                  controller: _remarkController,
                  decoration: const InputDecoration(labelText: 'Remark', border: OutlineInputBorder()),
                ),
              ),

              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: widget.onCancel,
                    child: const Text("Cancel"),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: _saveProduct,
                    child: const Text("Save"),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}
