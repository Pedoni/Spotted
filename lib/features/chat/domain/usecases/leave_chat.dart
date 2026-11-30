import 'package:spotted/features/chat/domain/repositories/chat_repository.dart';

class LeaveChat {
  const LeaveChat(this._repository);

  final ChatRepository _repository;

  Future<void> call(String chatId) => _repository.leaveChat(chatId);
}
