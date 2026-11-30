import 'package:spotted/core/error/failure.dart';
import 'package:spotted/features/auth/domain/repositories/auth_repository.dart';

class DeleteAccount {
  const DeleteAccount(this._repository);

  final AuthRepository _repository;

  /// La password attuale è obbligatoria: senza, non si chiama nemmeno il
  /// server. Per sicurezza chiede la stessa cosa che si chiede per cambiare
  /// email.
  Future<void> call({required String currentPassword}) {
    if (currentPassword.isEmpty) {
      throw const AuthFailure(AuthFailureReason.invalidInput);
    }
    return _repository.deleteAccount(currentPassword: currentPassword);
  }
}
