import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:change_user/models/job_model.dart';
import 'package:change_user/models/job_details.dart';
import 'package:change_user/providers/auth_provider.dart';

class JobService {
  static const String baseUrl = 'https://dev.api.change-networks.com/api/v1/job';

  final AuthProvider authProvider;

  JobService(this.authProvider);

  Future<List<Job>> getJobList() async {
    final url = '$baseUrl/get-job-list';
    final response = await http.get(
      Uri.parse(url),
      headers: {
        'Cookie': authProvider.cookie!,
        'Content-Type': 'application/json',
      },
    );

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      if (data['success'] == true && data['data'] != null) {
        return (data['data'] as List).map((e) => Job.fromJson(e)).toList();
      }
      throw Exception(data['message'] ?? 'No data found');
    } else {
      throw Exception('Failed to fetch jobs: ${response.statusCode}');
    }
  }

  Future<JobDetails> getJobById(String id) async {
    final url = '$baseUrl/get-job-id?id=$id';
    final response = await http.get(
      Uri.parse(url),
      headers: {
        'Cookie': authProvider.cookie!,
        'Content-Type': 'application/json',
      },
    );

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      if (data['success'] == true && data['data'] != null) {
        return JobDetails.fromJson(data['data']);
      }
      throw Exception(data['message'] ?? 'No data found');
    } else {
      throw Exception('Failed to fetch job: ${response.statusCode}');
    }
  }

  Future<bool> addJob(Map<String, dynamic> body) async {
    final url = '$baseUrl/add-job';
    final response = await http.post(
      Uri.parse(url),
      headers: {
        'Cookie': authProvider.cookie!,
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      return data['success'] == true;
    }
    return false;
  }

  Future<bool> deleteJob(String id) async {
    final url = '$baseUrl/delete-job';
    final response = await http.delete(
      Uri.parse(url),
      headers: {
        'Cookie': authProvider.cookie!,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'_id': id}),
    );

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      return data['success'] == true;
    }
    return false;
  }
}

