import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as encrypt;

class EncryptionHelper {
  static String encryptPassword(String plainText, String secretKey) {
    // Derive 256-bit key using sha256(secretKey)
    final key = encrypt.Key.fromBase16(
      sha256.convert(utf8.encode(secretKey)).toString(),
    );

    // Generate random IV (16 bytes)
    final ivBytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final iv = encrypt.IV(Uint8List.fromList(ivBytes));

    final encrypter = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));

    final encrypted = encrypter.encrypt(plainText, iv: iv);

    // Format: iv:encrypted
    return iv.base16 + ':' + encrypted.base16;
  }
}
