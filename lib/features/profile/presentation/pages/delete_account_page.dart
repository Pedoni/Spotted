import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spotted/core/error/failure.dart';
import 'package:spotted/core/error/failure_message.dart';
import 'package:spotted/core/router/app_routes.dart';
import 'package:spotted/core/widgets/error_view.dart';
import 'package:spotted/core/widgets/inline_progress.dart';
import 'package:spotted/core/widgets/skeleton.dart';
import 'package:spotted/features/auth/presentation/providers/auth_controllers.dart';
import 'package:spotted/features/auth/presentation/widgets/auth_error_banner.dart';
import 'package:spotted/features/auth/presentation/widgets/password_field.dart';
import 'package:spotted/features/channels/domain/entities/channel.dart';
import 'package:spotted/features/channels/presentation/providers/channels_providers.dart';
import 'package:spotted/features/channels/presentation/widgets/channel_skeletons.dart';
import 'package:spotted/features/channels/presentation/widgets/channel_tile.dart';
import 'package:spotted/l10n/app_localizations.dart';

/// Elimina il profilo: spiega cosa sparisce, chiede la password attuale e una
/// conferma. Chi ha dei canali non può: la pagina glieli mostra, da eliminare
/// prima uno per uno.
class DeleteAccountPage extends ConsumerWidget {
  const DeleteAccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final channels = ref.watch(myChannelsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.deleteProfile)),
      body: channels.when(
        loading: () =>
            const SkeletonScroll(child: ChannelTilesSkeleton(count: 3)),
        error: (error, _) => ErrorView(
          error: error,
          onRetry: () => ref.invalidate(myChannelsProvider),
        ),
        data: (channels) => _DeleteAccountBody(channels: channels),
      ),
    );
  }
}

class _DeleteAccountBody extends ConsumerStatefulWidget {
  const _DeleteAccountBody({required this.channels});

  final List<Channel> channels;

  @override
  ConsumerState<_DeleteAccountBody> createState() => _DeleteAccountBodyState();
}

class _DeleteAccountBodyState extends ConsumerState<_DeleteAccountBody> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteAccountConfirmTitle),
        content: Text(l10n.deleteAccountConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.deleteAccountConfirmAction),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Se l'eliminazione riesce l'utente esce, il router porta all'accesso e
    // questa pagina sparisce: da qui in poi non serve altro.
    final deleted = await ref
        .read(deleteAccountControllerProvider.notifier)
        .submit(currentPassword: _password.text);
    // Se ha scoperto che ci sono canali, la lista si aggiorna.
    if (!deleted && mounted) {
      final error = ref.read(deleteAccountControllerProvider).error;
      if (error is OwnsChannelsFailure) ref.invalidate(myChannelsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(deleteAccountControllerProvider);
    final ownsChannels = widget.channels.isNotEmpty;

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.deleteAccountIntro,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                  for (final item in [
                    l10n.deleteAccountItemSpots,
                    l10n.deleteAccountItemComments,
                    l10n.deleteAccountItemChats,
                    l10n.deleteAccountItemOther,
                    l10n.deleteAccountItemProfile,
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 3, right: 10),
                            child: Icon(
                              Icons.remove_circle_outline_rounded,
                              size: 18,
                            ),
                          ),
                          Expanded(child: Text(item)),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (ownsChannels) ...[
                    AuthErrorBanner(message: l10n.deleteAccountOwnsChannels),
                    const SizedBox(height: 8),
                    for (final channel in widget.channels)
                      ChannelTile(
                        channel: channel,
                        onTap: () => unawaited(
                          context.push(AppRoutes.channelPath(channel.slug)),
                        ),
                      ),
                  ] else ...[
                    Text(
                      l10n.deleteAccountPasswordHint,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    PasswordField(
                      controller: _password,
                      label: l10n.currentPasswordLabel,
                      onSubmitted: _submit,
                      validator: (v) => (v ?? '').isEmpty
                          ? l10n.validationCurrentPassword
                          : null,
                    ),
                    if (state.hasError) ...[
                      const SizedBox(height: 16),
                      AuthErrorBanner(
                        message: failureMessage(l10n, state.error!),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      onPressed: state.isLoading ? null : _submit,
                      child: state.isLoading
                          ? const InlineProgress()
                          : Text(l10n.deleteAccountSubmit),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
