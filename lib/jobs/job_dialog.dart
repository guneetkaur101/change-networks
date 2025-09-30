// lib/jobs/job_dialog.dart
import 'package:flutter/material.dart';
import 'job_api.dart';

// ======= Shared tokens (match Access / Weight / Jobs page) =======
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);

class _FlatCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const _FlatCard({required this.child, this.padding = const EdgeInsets.all(12)});
  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _border),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 10, offset: Offset(0, 6))],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Shows the add/edit dialog.
/// If [jobId] is provided, it will load details via [loader] and prefill the form.
/// Returns the **formData** that the caller should send:
///  - For Add: send it to POST /job/add-job (top-level fields).
///  - For Edit: wrap it as {id, formData} for POST /job/update-job.
Future<Map<String, dynamic>?> showJobDialog(
    BuildContext context, {
      String? jobId,
      required bool canEdit,
      required Future<JobDetail> Function(String id) loader,
    }) {
  return showGeneralDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dialog',
    transitionDuration: const Duration(milliseconds: 230),
    pageBuilder: (ctx, a1, a2) => Center(
      child: Material(color: Colors.transparent, child: _JobDialog(jobId: jobId, canEdit: canEdit, loader: loader)),
    ),
    transitionBuilder: (ctx, anim, sec, w) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: .98, end: 1).animate(curved),
          child: w,
        ),
      );
    },
  );
}

class _JobDialog extends StatefulWidget {
  final String? jobId;
  final bool canEdit;
  final Future<JobDetail> Function(String id) loader;
  const _JobDialog({required this.jobId, required this.canEdit, required this.loader});
  @override
  State<_JobDialog> createState() => _JobDialogState();
}

class _JobDialogState extends State<_JobDialog> {
  final _form = GlobalKey<FormState>();
  bool _loading = false;

  // Fields
  final _titleC = TextEditingController();
  final _categoryC = TextEditingController();
  final _timeC = TextEditingController();
  final _locationC = TextEditingController();
  final _slugC = TextEditingController();
  final _expC = TextEditingController();
  final _descriptionC = TextEditingController();
  final _requirementsC = TextEditingController();
  final _primarySkillsC = TextEditingController();
  final _secondarySkillsC = TextEditingController();
  final _positionC = TextEditingController();
  final _vacanciesC = TextEditingController();
  final _salaryC = TextEditingController();
  final _scheduleC = TextEditingController();
  final _typeC = TextEditingController();
  final _industryC = TextEditingController();
  final _tagsC = TextEditingController();
  final _noteC = TextEditingController();
  final _customQuestionsC = TextEditingController();

  // Dropdowns
  final _country = ValueNotifier<String?>(null);
  final _publish = ValueNotifier<String?>('open');

  @override
  void initState() {
    super.initState();
    if (widget.jobId != null) _load(widget.jobId!);
  }

  Future<void> _load(String id) async {
    setState(() => _loading = true);
    try {
      final d = await widget.loader(id);
      _titleC.text = d.title;
      _country.value = d.country.isEmpty ? null : d.country;
      _categoryC.text = d.category;
      _timeC.text = d.time;
      _locationC.text = d.location;
      _slugC.text = d.slug;
      _expC.text = d.expInYears;
      _descriptionC.text = d.description;
      _requirementsC.text = d.requirements;
      _primarySkillsC.text = d.primarySkills.join(', ');
      _secondarySkillsC.text = d.secondarySkills.join(', ');
      _positionC.text = d.position.join(', ');
      _publish.value = d.publishStatus.isEmpty ? 'open' : d.publishStatus;
      _vacanciesC.text = (d.vacancies ?? 0).toString();
      _salaryC.text = d.salary;
      _scheduleC.text = d.schedule;
      _typeC.text = d.type;
      _industryC.text = d.industry;
      _tagsC.text = d.tags.join(', ');
      _noteC.text = d.note;
      _customQuestionsC.text = (d.customQuestions).join(' | ');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _titleC.dispose();
    _categoryC.dispose();
    _timeC.dispose();
    _locationC.dispose();
    _slugC.dispose();
    _expC.dispose();
    _descriptionC.dispose();
    _requirementsC.dispose();
    _primarySkillsC.dispose();
    _secondarySkillsC.dispose();
    _positionC.dispose();
    _vacanciesC.dispose();
    _salaryC.dispose();
    _scheduleC.dispose();
    _typeC.dispose();
    _industryC.dispose();
    _tagsC.dispose();
    _noteC.dispose();
    _customQuestionsC.dispose();
    super.dispose();
  }

  InputDecoration _dec(String label) => InputDecoration(
    hintText: label,
    labelText: label,
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _primary, width: 1.2)),
  );

  List<String> _csv(String s) => s.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  List<String> _pipe(String s) => s.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  @override
  Widget build(BuildContext context) {
    final readOnly = !widget.canEdit;

    return _FlatCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 640),
        child: Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.jobId == null ? 'Add Job' : 'Edit Job',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _text)),
                const SizedBox(height: 12),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : Form(
                    key: _form,
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: LayoutBuilder(
                          builder: (context, c) {
                            final cols = c.maxWidth < 840 ? 1 : 3;
                            final w = (c.maxWidth - (16 * (cols - 1))) / cols;
                            Widget box(Widget child) => SizedBox(width: w, child: child);

                            return Wrap(
                              spacing: 16,
                              runSpacing: 12,
                              children: [
                                box(TextFormField(
                                  controller: _titleC,
                                  readOnly: readOnly,
                                  decoration: _dec('Job Title'),
                                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                                )),
                                box(ValueListenableBuilder<String?>(
                                  valueListenable: _country,
                                  builder: (_, v, __) => DropdownButtonFormField<String>(
                                    value: v,
                                    onChanged: readOnly ? null : (nv) => _country.value = nv,
                                    items: const ['India','United Arab Emirates','Saudi Arabia','USA','UK']
                                        .map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),
                                    decoration: _dec('Country'),
                                    validator: (_) => (_country.value == null || _country.value!.isEmpty) ? 'Required' : null,
                                  ),
                                )),
                                box(TextFormField(controller: _categoryC, readOnly: readOnly, decoration: _dec('Category'))),
                                box(TextFormField(controller: _timeC, readOnly: readOnly, decoration: _dec('Office Hours'))),
                                box(TextFormField(controller: _locationC, readOnly: readOnly, decoration: _dec('Job Location'))),
                                box(TextFormField(controller: _slugC, readOnly: readOnly, decoration: _dec('Slug'))),
                                box(TextFormField(controller: _expC, readOnly: readOnly, decoration: _dec('Experience Year'))),
                                box(ValueListenableBuilder<String?>(
                                  valueListenable: _publish,
                                  builder: (_, v, __) => DropdownButtonFormField<String>(
                                    value: v,
                                    onChanged: readOnly ? null : (nv) => _publish.value = nv,
                                    items: const ['open','close','closed','draft']
                                        .map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),
                                    decoration: _dec('Publish Status'),
                                    validator: (_) => (_publish.value == null || _publish.value!.isEmpty) ? 'Required' : null,
                                  ),
                                )),
                                box(TextFormField(controller: _vacanciesC, readOnly: readOnly, keyboardType: TextInputType.number, decoration: _dec('No. of vacancy'))),
                                box(TextFormField(controller: _salaryC, readOnly: readOnly, decoration: _dec('Salary'))),
                                box(TextFormField(controller: _scheduleC, readOnly: readOnly, decoration: _dec('Schedule'))),
                                box(TextFormField(controller: _typeC, readOnly: readOnly, decoration: _dec('Type'))),
                                box(TextFormField(controller: _industryC, readOnly: readOnly, decoration: _dec('Industry'))),
                                box(TextFormField(controller: _positionC, readOnly: readOnly, decoration: _dec('Add position (comma separated)'))),
                                box(TextFormField(controller: _primarySkillsC, readOnly: readOnly, decoration: _dec('Primary Skills (comma separated)'))),
                                box(TextFormField(controller: _secondarySkillsC, readOnly: readOnly, decoration: _dec('Secondary Skills (comma separated)'))),
                                box(TextFormField(controller: _tagsC, readOnly: readOnly, decoration: _dec('Tags (comma separated)'))),
                                box(TextFormField(controller: _customQuestionsC, readOnly: readOnly, decoration: _dec('Custom Questions (pipe | separated)'))),
                                box(TextFormField(controller: _noteC, readOnly: readOnly, decoration: _dec('Note'))),

                                // wide areas
                                SizedBox(width: c.maxWidth, child: TextFormField(
                                  controller: _descriptionC, readOnly: readOnly, minLines: 4, maxLines: 8, decoration: _dec('Description (HTML or text)'),
                                )),
                                SizedBox(width: c.maxWidth, child: TextFormField(
                                  controller: _requirementsC, readOnly: readOnly, minLines: 4, maxLines: 8, decoration: _dec('Requirements (HTML or text)'),
                                )),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(onPressed: () => Navigator.pop(context, null), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: readOnly ? null : () {
                        if (!_form.currentState!.validate()) return;

                        // IMPORTANT: vacancies as STRING (your sample sends "2")
                        final vacanciesStr = _vacanciesC.text.trim();

                        final formData = <String, dynamic>{
                          'title': _titleC.text.trim(),
                          'country': _country.value ?? '',
                          'category': _categoryC.text.trim(),
                          'time': _timeC.text.trim(),
                          'location': _locationC.text.trim(),
                          'slug': _slugC.text.trim(),
                          'expInYears': _expC.text.trim(),
                          'primarySkills': _csv(_primarySkillsC.text),
                          'secondarySkills': _csv(_secondarySkillsC.text),
                          'position': _csv(_positionC.text),
                          'publishStatus': _publish.value ?? 'open',
                          'vacancies': vacanciesStr.isEmpty ? '0' : vacanciesStr, // <-- send as string
                          'salary': _salaryC.text.trim(),
                          'schedule': _scheduleC.text.trim(),
                          'type': _typeC.text.trim(),
                          'description': _descriptionC.text.trim(),
                          'requirements': _requirementsC.text.trim(),
                          'industry': _industryC.text.trim(),
                          'tags': _csv(_tagsC.text),
                          'note': _noteC.text.trim(),
                          'customQuestions': _pipe(_customQuestionsC.text),
                        };

                        Navigator.pop(context, formData);
                      },
                      child: const Text('Submit'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
