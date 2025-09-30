import 'dart:convert';
import 'package:http/http.dart' as http;
import 'encryption_helper.dart';

class AuthService {
  static const String baseUrl = 'https://dev.api.change-networks.com';

  //  Must match backend's secretKey used in Node.js crypto
  static const String secretKey = "7a2d70b731859b495206127586f6d877fc0f6dd41ebae3eff951f7ba2e1fc97e";

  static Future<Map<String, dynamic>?> login(String email, String password) async {
    final url = Uri.parse('$baseUrl/api/v1/admin/login');

    try {
      // Encrypt password before sending
      final encryptedPassword = EncryptionHelper.encryptPassword(password, secretKey);
      print(" Sending login request to $url with email: $email");
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'email': email,
          'password': encryptedPassword,
        }),
      );
// print ("Received response: ${response.statusCode} - ${response.body}");
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);

        if (body['success'] == true) {
          final cookie = response.headers['set-cookie'];
 print("Login successful for user $email");
          return {
            'success': true,
            'cookie': cookie,
            'message': body['message'] ?? 'Logged in successfully',
          };
        }

        return {'success': false, 'message': body['message'] ?? 'Login failed'};
      } else {
        return {'success': false, 'message': 'Server error'};
      }
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }
}
