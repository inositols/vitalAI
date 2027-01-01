import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass.dart';
import 'theme.dart';

/// Whose clinical references, voices and speech code VitalAI uses.
class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      appBar: glassBar(context, 'Credits'),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _Row(
            icon: Icons.menu_book_outlined,
            title: 'Dictionary',
            subtitle: 'English-Dictionary-Open-Source & VitalAI Evidence',
            onTap: () => open(
              const LicenseText(
                title: 'Dictionary',
                files: ['dictionary_source', 'dictionary'],
              ),
            ),
          ),
          _Row(
            icon: Icons.graphic_eq,
            title: 'Speech',
            subtitle: 'Ana listener, NVIDIA NeMo, Silero & ONNX Runtime',
            onTap: () =>
                open(const LicenseText(title: 'Speech', files: ['speech'])),
          ),
          _Row(
            icon: Icons.code,
            title: 'Software',
            subtitle: 'Flutter and the packages VitalAI uses',
            onTap: () =>
                showLicensePage(context: context, applicationName: 'VitalAI'),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AnaColors.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      leading: Icon(icon, color: colors.ink),
      title: Text(
        title,
        style: TextStyle(
          color: colors.ink,
          fontSize: 19,
          fontWeight: FontWeight.w600,
          fontFamily: serif,
        ),
      ),
      subtitle: Text(subtitle, style: TextStyle(color: colors.faint)),
      trailing: Icon(Icons.chevron_right, color: colors.faint),
      onTap: onTap,
    );
  }
}

/// License text files from assets/licenses, rendered cleanly without extra deps.
class LicenseText extends StatefulWidget {
  const LicenseText({super.key, required this.title, required this.files});

  final String title;
  final List<String> files;

  @override
  State<LicenseText> createState() => _LicenseTextState();
}

class _LicenseTextState extends State<LicenseText> {
  late final _text = Future.wait([
    for (final file in widget.files)
      rootBundle.loadString('assets/licenses/$file.md'),
  ]).then((texts) => texts.join('\n\n────────────────────────\n\n'));

  @override
  Widget build(BuildContext context) {
    final colors = AnaColors.of(context);
    return Scaffold(
      appBar: glassBar(context, widget.title),
      body: FutureBuilder(
        future: _text,
        builder: (context, text) => !text.hasData
            ? const SizedBox()
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 48),
                child: SelectableText(
                  text.data!,
                  style: TextStyle(color: colors.ink, fontSize: 14, height: 1.5),
                ),
              ),
      ),
    );
  }
}
