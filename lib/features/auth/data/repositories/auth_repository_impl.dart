import 'dart:async';
import 'dart:io';

import 'package:spotted/core/error/failure.dart';
import 'package:spotted/core/error/failure_guard.dart';
import 'package:spotted/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:spotted/features/auth/domain/entities/app_user.dart';
import 'package:spotted/features/auth/domain/repositories/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthRepositoryImpl implements AuthRepository {
  const AuthRepositoryImpl(this._dataSource);

  final AuthRemoteDataSource _dataSource;

  @override
  AppUser? get currentUser => _toUser(_dataSource.currentUser);

  @override
  Stream<AppUser?> watchUser() async* {
    yield currentUser;
    yield* _dataSource.authStateChanges
        .map((state) => _toUser(state.session?.user))
        .distinct();
  }

  @override
  Future<void> signIn({required String email, required String password}) {
    return _guard(
      () => _dataSource.signIn(email: email, password: password),
    );
  }

  @override
  Future<void> signUp({
    required String email,
    required String password,
    required String username,
    required String firstName,
    required String lastName,
  }) {
    return _guard(
      () => _dataSource.signUp(
        email: email,
        password: password,
        username: username,
        firstName: firstName,
        lastName: lastName,
      ),
    );
  }

  @override
  Future<void> signOut() => _guard(_dataSource.signOut);

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) {
    return _guard(() async {
      await _verifyPassword(currentPassword);
      await _dataSource.updatePassword(newPassword);
    });
  }

  @override
  Future<void> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) {
    return _guard(() async {
      await _verifyPassword(currentPassword);
      await _dataSource.updateEmail(newEmail);
    });
  }

  @override
  Future<void> deleteAccount({required String currentPassword}) {
    return _guard(() async {
      await _verifyPassword(currentPassword);
      // Una chiamata al database (RPC): i suoi errori (`SP003`, rete) li
      // traduce `guardFailures`.
      await guardFailures(_dataSource.deleteAccount);
      // L'utente non esiste più: si toglie la sessione dal telefono. Se non
      // riesce non importa, il token non vale comunque più.
      try {
        await _dataSource.signOutLocal();
      } on Exception {
        // Ignorato di proposito.
      }
    });
  }

  /// La password attuale sbagliata ha un messaggio suo (non "email o password
  /// non corretti": l'email è quella dell'utente).
  Future<void> _verifyPassword(String password) async {
    try {
      await _dataSource.verifyPassword(password);
    } on AuthException catch (e) {
      if (e.code == 'invalid_credentials') {
        throw const AuthFailure(AuthFailureReason.wrongPassword);
      }
      rethrow;
    }
  }

  @override
  Future<bool> isUsernameAvailable(String username) {
    return _guard(() => _dataSource.isUsernameAvailable(username));
  }

  AppUser? _toUser(User? user) {
    if (user == null) return null;
    return AppUser(
      id: user.id,
      email: user.email ?? '',
      pendingEmail: user.newEmail,
    );
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on Failure {
      rethrow;
    } on AuthRetryableFetchException {
      throw const NetworkFailure();
    } on AuthException catch (e) {
      throw _mapAuthException(e);
    } on SocketException {
      throw const NetworkFailure();
    } on TimeoutException {
      throw const NetworkFailure();
    } on Exception catch (e) {
      throw UnknownFailure(e.toString());
    }
  }

  AuthFailure _mapAuthException(AuthException e) {
    final reason = switch (e.code) {
      'invalid_credentials' => AuthFailureReason.invalidCredentials,
      'user_already_exists' || 'email_exists' => AuthFailureReason.emailTaken,
      'weak_password' => AuthFailureReason.weakPassword,
      'same_password' => AuthFailureReason.samePassword,
      'email_address_invalid' => AuthFailureReason.invalidInput,
      _ when e.message.contains('Database error saving new user') =>
        AuthFailureReason.usernameTaken,
      _ => AuthFailureReason.unknown,
    };
    return AuthFailure(reason, e.message);
  }
}
