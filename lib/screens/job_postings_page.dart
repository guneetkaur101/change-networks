import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:change_user/models/job_model.dart';
import 'package:change_user/models/job_details.dart';
import 'package:change_user/providers/auth_provider.dart';
import 'package:change_user/services/job_service.dart';

// -----------------------------------------------------------------------------
// Extension (helper)
// -----------------------------------------------------------------------------
extension StringExtension on String {
  String capitalize() {
    if (isEmpty) return this;
    return "${this[0].toUpperCase()}${substring(1)}";
  }
}

// -----------------------------------------------------------------------------
// Job Postings Page
// -----------------------------------------------------------------------------
class JobPostingsPage extends StatefulWidget {
  const JobPostingsPage({super.key});

  @override
  State<JobPostingsPage> createState() => _JobPostingsPageState();
}

class _JobPostingsPageState extends State<JobPostingsPage> {
  late JobService _jobService;

  List<Job> _jobs = [];
  List<Job> _filteredJobs = [];
  bool _isLoading = true;
  String _error = '';
  final TextEditingController _searchController = TextEditingController();
  String _publishFilter = 'all';

  Set<String> _selectedJobs = {}; // <-- Track selected jobs

  @override
  void initState() {
    super.initState();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    _jobService = JobService(authProvider);
    _fetchJobs();
    _searchController.addListener(_filterJobs);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Fetch jobs
  // ---------------------------------------------------------------------------
  Future<void> _fetchJobs() async {
    setState(() {
      _isLoading = true;
      _error = '';
    });

    try {
      final jobs = await _jobService.getJobList();
      setState(() {
        _jobs = jobs;
        _filterJobs();
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Error fetching jobs: $e';
        _isLoading = false;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Filter jobs
  // ---------------------------------------------------------------------------
  void _filterJobs() {
    String query = _searchController.text.toLowerCase();
    List<Job> filtered = _jobs.where((job) {
      bool matchesSearch = job.jobType.toLowerCase().contains(query) ||
          job.country.toLowerCase().contains(query) ||
          job.experience.toLowerCase().contains(query);
      bool matchesFilter =
          _publishFilter == 'all' || job.publish == _publishFilter;
      return matchesSearch && matchesFilter;
    }).toList();

    setState(() {
      _filteredJobs = filtered;
    });
  }

  // ---------------------------------------------------------------------------
  // View job details
  // ---------------------------------------------------------------------------
  Future<void> _viewJobDetails(Job job) async {
    try {
      final JobDetails detailedJob = await _jobService.getJobById(job.id);

      await showDialog(
        context: context,
        builder: (context) {
          return Dialog(
            shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Container(
              padding: const EdgeInsets.all(16),
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Job Details',
                      style:
                      TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columnSpacing: 20,
                      columns: const [
                        DataColumn(label: Text('Field')),
                        DataColumn(label: Text('Value')),
                      ],
                      rows: [
                        DataRow(cells: [
                          const DataCell(Text('ID')),
                          DataCell(Text(detailedJob.id))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Title')),
                          DataCell(Text(detailedJob.title))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Category')),
                          DataCell(Text(detailedJob.category))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Time')),
                          DataCell(Text(detailedJob.time))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Country')),
                          DataCell(Text(detailedJob.country))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Location')),
                          DataCell(Text(detailedJob.location))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Experience')),
                          DataCell(Text(detailedJob.expInYears))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Publish Status')),
                          DataCell(Text(detailedJob.publishStatus.capitalize()))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Vacancies')),
                          DataCell(Text(detailedJob.vacancies.toString()))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Salary')),
                          DataCell(Text(detailedJob.salary))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Type')),
                          DataCell(Text(detailedJob.type))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Industry')),
                          DataCell(Text(detailedJob.industry))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Updated At')),
                          DataCell(Text(detailedJob.updatedAt))
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Created At')),
                          DataCell(Text(detailedJob.createdAt))
                        ]),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error fetching job details: $e')),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Delete job
  // ---------------------------------------------------------------------------
  Future<void> _confirmDelete(Job job) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Delete'),
        content: Text('Are you sure you want to delete "${job.jobType}"?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );

    if (confirm == true) {
      final success = await _jobService.deleteJob(job.id);
      if (success) {
        _fetchJobs();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete job')),
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Job Postings'),
        actions: [
          // Select All checkbox
          Checkbox(
            value: _selectedJobs.length == _filteredJobs.length &&
                _filteredJobs.isNotEmpty,
            onChanged: (val) {
              setState(() {
                if (val == true) {
                  _selectedJobs =
                      _filteredJobs.map((job) => job.id).toSet();
                } else {
                  _selectedJobs.clear();
                }
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchJobs,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    decoration: const InputDecoration(
                      labelText: 'Search by Job Type, Country, or Experience',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                DropdownButton<String>(
                  value: _publishFilter,
                  items: ['all', 'open', 'close']
                      .map((val) => DropdownMenuItem(
                      value: val, child: Text(val.capitalize())))
                      .toList(),
                  onChanged: (val) {
                    setState(() => _publishFilter = val!);
                    _filterJobs();
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error.isNotEmpty
                ? Center(
              child: Text(_error,
                  style: const TextStyle(color: Colors.red)),
            )
                : _filteredJobs.isEmpty
                ? const Center(child: Text('No jobs found.'))
                : Expanded(
              child: RefreshIndicator(
                onRefresh: _fetchJobs,
                child: ListView.builder(
                  itemCount: _filteredJobs.length,
                  itemBuilder: (context, index) {
                    final job = _filteredJobs[index];
                    return JobCard(
                      job: job,
                      isSelected:
                      _selectedJobs.contains(job.id),
                      onSelected: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedJobs.add(job.id);
                          } else {
                            _selectedJobs.remove(job.id);
                          }
                        });
                      },
                      onViewDetails: () =>
                          _viewJobDetails(job),
                      onDelete: () => _confirmDelete(job),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Job Card Widget with Hover Effect
// -----------------------------------------------------------------------------
class JobCard extends StatefulWidget {
  final Job job;
  final bool isSelected;
  final ValueChanged<bool?> onSelected;
  final VoidCallback onViewDetails;
  final VoidCallback onDelete;

  const JobCard({
    super.key,
    required this.job,
    required this.isSelected,
    required this.onSelected,
    required this.onViewDetails,
    required this.onDelete,
  });

  @override
  State<JobCard> createState() => _JobCardState();
}

class _JobCardState extends State<JobCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: _isHovered
              ? [BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 6))]
              : [BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2))],
        ),
        child: ListTile(
          leading: Checkbox(
            value: widget.isSelected,
            onChanged: widget.onSelected,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          title: Text(widget.job.jobType,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            '${widget.job.country} • ${widget.job.experience} • ${widget.job.publish.capitalize()}',
            style: const TextStyle(color: Colors.grey),
          ),
          trailing: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: _isHovered ? 1.0 : 0.0,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.edit, color: Colors.blueAccent),
                  onPressed: widget.onViewDetails,
                ),
                IconButton(
                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                  onPressed: widget.onDelete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
