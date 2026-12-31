import 'package:flutter/material.dart';

import 'client_support_chat_page.dart';

/// Dashboard entry to the same Support Chat used by the client tab.
class ClientStaffSupportPage extends StatelessWidget {
  const ClientStaffSupportPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) =>
      ClientSupportChatPage(clientId: clientId, title: 'Staff Support');
}
