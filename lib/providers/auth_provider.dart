// import 'package:flutter/material.dart';
//
// class AuthProvider extends ChangeNotifier {
//   bool _loggedIn = false;
//   String? _token;
//
//   bool get isLoggedIn => _loggedIn;
//   String? get token => _token;
//
//   void login() {
//     _loggedIn = true;
//     notifyListeners();
//   }
//
//   void logout() {
//     _loggedIn = false;
//     notifyListeners();
//   }
// }
import 'package:flutter/material.dart';
import '../services/auth_service.dart';

class AuthProvider extends ChangeNotifier {
  bool _loggedIn = false;
  bool get isLoggedIn => _loggedIn;

  String? _cookie;
  String? get cookie => _cookie;

  /// Login with email & password via AuthService
  Future<bool> login(String email, String password) async {
    final result = await AuthService.login(email, password);
    if (result != null && result['success'] == true) {
      _loggedIn = true;
      _cookie = result['cookie'];
      notifyListeners();
      return true;
    }
    return false;
  }

  void logout() {
    _loggedIn = false;
    _cookie = null;
    notifyListeners();
  }
}
