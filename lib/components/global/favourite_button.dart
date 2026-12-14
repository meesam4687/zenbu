import 'package:material_ui/material_ui.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class FavouriteButton extends StatefulWidget {
  const FavouriteButton({
    super.key,
    required this.isFavourite,
    required this.onToggle,
  });

  final bool isFavourite;
  final Future<Map<String, dynamic>> Function() onToggle;

  @override
  State<FavouriteButton> createState() => _FavouriteButtonState();
}

class _FavouriteButtonState extends State<FavouriteButton> {
  late bool _isFavourite;
  bool _isToggling = false;

  @override
  void initState() {
    super.initState();
    _isFavourite = widget.isFavourite;
  }

  @override
  void didUpdateWidget(covariant FavouriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isFavourite != oldWidget.isFavourite) {
      _isFavourite = widget.isFavourite;
    }
  }

  Future<void> _handleToggle() async {
    if (_isToggling) return;
    setState(() {
      _isToggling = true;
    });

    try {
      final response = await widget.onToggle();
      if (response['errors'] != null) {
        if (mounted) {
          final errors = response['errors'] as List?;
          final firstError = (errors != null && errors.isNotEmpty)
              ? errors[0]
              : null;
          final errMsg =
              (firstError is Map ? firstError['message']?.toString() : null) ??
              context.l10n.unknownGraphQLError;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.failedToToggleFavorite(errMsg)),
            ),
          );
        }
      } else if (mounted) {
        setState(() {
          _isFavourite = !_isFavourite;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.errorPrefix(e.toString()))),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isToggling = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ClipOval(
      child: Material(
        color: _isToggling
            ? Colors.grey.shade600
            : (_isFavourite
                  ? Colors.red.shade600
                  : colorScheme.primaryContainer),
        child: InkWell(
          onTap: _isToggling ? null : _handleToggle,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: _isToggling
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Icon(
                      _isFavourite ? Icons.favorite : Icons.favorite_border,
                      color: _isFavourite
                          ? Colors.white
                          : colorScheme.onPrimaryContainer,
                      size: 20,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
