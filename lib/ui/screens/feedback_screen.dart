import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../storage/session_repository.dart';
import '../components/star_rating.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

/// Optional rating, like/dislike and private notes. All fields optional;
/// skipping records nothing.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, required this.entry});
  final SessionEntry entry;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  late int? _rating = widget.entry.rating;
  late bool? _liked = widget.entry.liked;
  late final TextEditingController _notes = TextEditingController(
    text: widget.entry.notes,
  );

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    AppScope.read(context).sessions.saveFeedback(
      widget.entry,
      rating: _rating,
      liked: _liked,
      notes: _notes.text,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return VelvetPage(
      title: 'Rate that session?',
      subtitle: 'How was it overall?',
      chains: true,
      children: <Widget>[
        const SizedBox(height: 16),
        StarRating(
          value: _rating,
          size: 40,
          onChanged: (int v) => setState(() => _rating = v),
        ),
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            Expanded(
              child: _ToggleBig(
                label: 'Liked',
                icon: VelvetIcons.thumbUp,
                selected: _liked == true,
                onTap: () =>
                    setState(() => _liked = _liked == true ? null : true),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _ToggleBig(
                label: 'Disliked',
                icon: VelvetIcons.thumbDown,
                selected: _liked == false,
                onTap: () =>
                    setState(() => _liked = _liked == false ? null : false),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _notes,
          maxLines: 3,
          maxLength: SessionRepository.maxNotesLength,
          style: style.text.body,
          decoration: const InputDecoration(
            labelText: 'Notes (optional, private)',
          ),
        ),
        const SizedBox(height: 16),
        VelvetButton(
          label: 'Save',
          kind: VelvetButtonKind.primary,
          onPressed: _save,
        ),
        const SizedBox(height: 8),
        VelvetButton(
          label: 'Skip',
          kind: VelvetButtonKind.quiet,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _ToggleBig extends StatelessWidget {
  const _ToggleBig({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final VelvetIcons icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    label: label,
    excludeSemantics: true,
    child: VelvetButton(
      label: label,
      icon: icon,
      kind: selected ? VelvetButtonKind.primary : VelvetButtonKind.secondary,
      onPressed: onTap,
    ),
  );
}
