import 'dart:io';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'Products_model.dart';
import 'api_new.dart';

class UploadExcelDialog extends StatefulWidget {
  const UploadExcelDialog({super.key});

  @override
  State<UploadExcelDialog> createState() => _UploadExcelDialogState();
}

class _UploadExcelDialogState extends State<UploadExcelDialog> {
  File? _excelFile;
  bool _isLoading = false;
  final ApiService _apiService = ApiService();
  String? _statusMessage;

  Future<void> _pickExcelFile() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx']);
    if (result != null && result.files.single.path != null) {
      setState(() {
        _excelFile = File(result.files.single.path!);
        _statusMessage = "File selected: ${result.files.single.name}";
      });
    }
  }

  Future<void> _uploadExcelData() async {
    if (_excelFile == null) {
      setState(() => _statusMessage = "No file selected");
      return;
    }

    setState(() {
      _isLoading = true;
      _statusMessage = "Reading file...";
    });

    try {
      final bytes = _excelFile!.readAsBytesSync();
      final excel = Excel.decodeBytes(bytes);
      final sheet = excel.tables[excel.tables.keys.first];

      if (sheet == null) {
        setState(() => _statusMessage = "Invalid Excel file format");
        return;
      }

      // Skipping header row
      final dataRows = sheet.rows.skip(1);

      for (final row in dataRows) {
        if (row.length < 12) continue;

        final product = Product(
          id: "",
          brand: row[0]?.value.toString() ?? "",
          exWork: row[1]?.value.toString() ?? "",
          qty: int.tryParse(row[2]?.value.toString() ?? "0") ?? 0,
          modelNo: row[3]?.value.toString() ?? "",
          description: row[4]?.value.toString() ?? "",
          stockStatus: row[5]?.value.toString() ?? "",
          conditionStatus: row[6]?.value.toString() ?? "",
          category: row[7]?.value.toString() ?? "",
          series: row[8]?.value.toString() ?? "",
          remark: row[9]?.value.toString() ?? "",
          price: Price(
            lvl1: int.tryParse(row[10]?.value.toString() ?? "0"),
            lvl2: int.tryParse(row[11]?.value.toString() ?? "0"),
          ),
        );

        await _apiService.addProduct(product);
      }

      setState(() {
        _isLoading = false;
        _statusMessage = "Upload completed successfully!";
      });

      Navigator.of(context).pop(true); // Close dialog and signal success
    } catch (e) {
      setState(() {
        _isLoading = false;
        _statusMessage = "Error: ${e.toString()}";
      });
    }
  }

  Widget _buildInstructions() {
    return const Padding(
      padding: EdgeInsets.only(bottom: 10.0),
      child: Text(
        "Excel Format:\n"
            "Columns (in order): Brand, ExWork, Qty, Model No, Description,\n"
            "Stock Status, Condition Status, Category, Series, Remark, L1, L2",
        style: TextStyle(fontSize: 14, color: Colors.black54),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("Upload Excel"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildInstructions(),
          ElevatedButton.icon(
            icon: const Icon(Icons.upload_file),
            label: const Text("Pick Excel File"),
            onPressed: _pickExcelFile,
          ),
          const SizedBox(height: 10),
          if (_excelFile != null) Text("Selected: ${_excelFile!.path.split('/').last}"),
          if (_statusMessage != null) Text(_statusMessage!, style: const TextStyle(color: Colors.blue)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          onPressed: _isLoading ? null : _uploadExcelData,
          child: _isLoading
              ? const CircularProgressIndicator()
              : const Text("Upload"),
        ),
      ],
    );
  }
}
