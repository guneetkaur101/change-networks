// lib/candidates/candidate_detail_dialog.dart
import 'package:flutter/material.dart';
import 'candidate_api.dart';

const _primary = Color(0xFF0B63F6);
const _text = Color(0xFF0F172A);
const _border = Color(0xFFE6EAF5);

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: _primary,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .2)),
          ),
          Padding(
            padding: const EdgeInsets.all(12.0),
            child: child,
          ),
        ],
      ),
    );
  }
}

Future<void> showCandidateDetailDialog(
    BuildContext context, {
      required CandidateDetailsBundle bundle,
      required void Function(String candidateInfoId) pdfOpener,
    }) {
  final info = bundle.candidateInfo;
  final details = bundle.candidateDetails;
  final addr = (details['address'] as Map?)?.cast<String, dynamic>() ?? const {};
  final primary = (info['primarySkills'] as List?) ?? const [];
  final secondary = (info['secondarySkills'] as List?) ?? const [];

  return showGeneralDialog<void>(
    context: context,
    barrierLabel: 'Candidate Details',
    barrierDismissible: true,
    transitionDuration: const Duration(milliseconds: 230),
    pageBuilder: (ctx, a1, a2) => Center(
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920, maxHeight: 720),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _border),
              boxShadow: const [
                BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, 12)),
              ],
            ),
            child: Scaffold(
              backgroundColor: Colors.white,
              appBar: AppBar(
                automaticallyImplyLeading: false,
                elevation: 0,
                backgroundColor: Colors.white,
                title: const Text('Candidate Details',
                    style: TextStyle(color: _text, fontWeight: FontWeight.w800)),
                centerTitle: false,
                actions: [
                  TextButton.icon(
                    onPressed: () => pdfOpener(info['_id']?.toString() ?? ''),
                    icon: const Icon(Icons.download, size: 18),
                    label: const Text('Candidate Info'),
                    style: TextButton.styleFrom(foregroundColor: _text),
                  ),
                  const SizedBox(width: 6),
                  if ((info['resumeUrl'] ?? '').toString().isNotEmpty)
                    TextButton.icon(
                      onPressed: () => pdfOpener(info['_id']?.toString() ?? ''),
                      icon: const Icon(Icons.file_download, size: 18),
                      label: const Text('Resume (CV)'),
                      style: TextButton.styleFrom(foregroundColor: _text),
                    ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, color: _text),
                    tooltip: 'Close',
                  ),
                  const SizedBox(width: 6),
                ],
              ),
              body: Scrollbar(
                thumbVisibility: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: ListView(
                    children: [
                      _SectionCard(
                        title: 'CANDIDATE INFORMATION',
                        child: Column(
                          children: [
                            _row('Name', (bundle.candidate['fullName'] ?? '').toString()),
                            _row('Whatsapp Number', (bundle.candidate['whatsAppNum'] ?? '').toString()),
                            _row('Mobile Number', (bundle.candidate['phone'] ?? '').toString()),
                            _row('Email', (bundle.candidate['email'] ?? '').toString()),
                            _row('Address Area', (addr['street'] ?? '').toString()),
                            _row('City', (addr['city'] ?? '').toString()),
                            _row('State', (addr['state'] ?? '').toString()),
                            _row('Country', (addr['country'] ?? '').toString()),
                          ],
                        ),
                      ),
                      _SectionCard(
                        title: 'SKILLS',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Primary Skills',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, color: _text)),
                            const SizedBox(height: 8),
                            ...primary.map((e) => _skillRow(e)).toList(),
                            const SizedBox(height: 16),
                            const Text('Secondary Skills',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, color: _text)),
                            const SizedBox(height: 8),
                            ...secondary.map((e) => _skillRow(e)).toList(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, sec, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: .98, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

Widget _row(String label, String value) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 8.0),
    child: Row(
      children: [
        SizedBox(
          width: 180,
          child: Text(label,
              style: const TextStyle(
                  fontWeight: FontWeight.w600, color: _text)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 42,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(value.isEmpty ? '—' : value,
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    ),
  );
}

Widget _skillRow(dynamic e) {
  final name = (e is Map) ? (e['name'] ?? '').toString() : e.toString();
  return Container(
    height: 42,
    margin: const EdgeInsets.only(bottom: 8),
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(name.isEmpty ? '—' : name),
  );
}
