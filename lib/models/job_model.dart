class Job {
  final String id;
  final String jobType;
  final String country;
  final String experience;
  final String publish;

  Job({
    required this.id,
    required this.jobType,
    required this.country,
    required this.experience,
    required this.publish,
  });

  factory Job.fromJson(Map<String, dynamic> json) {
    return Job(
      id: json['_id'],
      jobType: json['jobType'],
      country: json['country'],
      experience: json['experience'],
      publish: json['publish'],
    );
  }
}