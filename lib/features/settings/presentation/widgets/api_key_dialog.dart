import 'package:flutter/material.dart';
import '../../../../core/theme/design_tokens.dart';

class ApiKeyDialog extends StatefulWidget {
  final String currentApiKey;
  final Function(String newKey) onSave;

  const ApiKeyDialog({
    super.key,
    required this.currentApiKey,
    required this.onSave,
  });

  @override
  State<ApiKeyDialog> createState() => _ApiKeyDialogState();
}

class _ApiKeyDialogState extends State<ApiKeyDialog> {
  late TextEditingController _apiKeyController;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _apiKeyController = TextEditingController(text: widget.currentApiKey);
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xxl)),
      title: const Row(
        children: [
          Icon(Icons.auto_awesome_rounded, color: AppColors.tertiary, size: 24),
          SizedBox(width: 10),
          Expanded(child: Text('AI Provider API Key')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Enter your River AI (rv_...) or Google Gemini (AIza...) API Key for live clinical AI responses. Stored locally using encrypted storage.',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _apiKeyController,
            obscureText: _obscureKey,
            decoration: InputDecoration(
              hintText: 'rv_... or AIzaSy...',
              labelText: 'River AI or Gemini Key',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureKey ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                  size: 20,
                ),
                onPressed: () {
                  setState(() {
                    _obscureKey = !_obscureKey;
                  });
                },
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            widget.onSave(_apiKeyController.text.trim());
            Navigator.pop(context);
          },
          child: const Text('Save Key'),
        ),
      ],
    );
  }
}
