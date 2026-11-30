import 'package:spotted/core/error/failure.dart';
import 'package:spotted/l10n/app_localizations.dart';

/// Traduce un errore (di solito un [Failure]) in un testo per l'utente.
String failureMessage(AppLocalizations l10n, Object error) {
  return switch (error) {
    AuthFailure(:final reason) => switch (reason) {
      AuthFailureReason.invalidCredentials => l10n.errorInvalidCredentials,
      AuthFailureReason.emailTaken => l10n.errorEmailTaken,
      AuthFailureReason.usernameTaken => l10n.errorUsernameTaken,
      AuthFailureReason.weakPassword => l10n.errorWeakPassword,
      AuthFailureReason.wrongPassword => l10n.errorWrongPassword,
      AuthFailureReason.samePassword => l10n.errorSamePassword,
      AuthFailureReason.invalidInput => l10n.errorInvalidInput,
      AuthFailureReason.unknown => l10n.errorGeneric,
    },
    ImageFailure(:final reason) => switch (reason) {
      ImageFailureReason.tooLarge => l10n.errorImageTooLarge,
      ImageFailureReason.invalid => l10n.errorImageInvalid,
    },
    LimitFailure(:final reason) => switch (reason) {
      LimitReason.unansweredMessages => l10n.errorLimitMessages,
      LimitReason.pendingSpots => l10n.errorLimitSpots,
    },
    OwnsChannelsFailure() => l10n.errorOwnsChannels,
    ValidationFailure() => l10n.errorInvalidInput,
    ConflictFailure() => l10n.errorConflict,
    PermissionFailure() => l10n.errorPermission,
    SessionExpiredFailure() => l10n.errorSessionExpired,
    NotFoundFailure() => l10n.errorNotFound,
    NetworkFailure() => l10n.errorNetwork,
    _ => l10n.errorGeneric,
  };
}
