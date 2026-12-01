part of '../picture_bank_screen.dart';

/// Visualizador em tela cheia com zoom interativo ilimitado (pinch-to-zoom e pan contínuo)
class PictureDetailViewerScreen extends StatefulWidget {
  final PictureEntry picture;
  final VoidCallback? onDelete;
  final VoidCallback? onJumpToTab;
  final Future<void> Function(String updatedCaption)? onCaptionUpdated;
  final Future<PictureEntry?> Function(PictureEntry current)? onEdit;

  const PictureDetailViewerScreen({
    super.key,
    required this.picture,
    this.onDelete,
    this.onJumpToTab,
    this.onCaptionUpdated,
    this.onEdit,
  });

  @override
  State<PictureDetailViewerScreen> createState() =>
      _PictureDetailViewerScreenState();
}

class _PictureDetailViewerScreenState extends State<PictureDetailViewerScreen> {
  final TransformationController _controller = TransformationController();
  bool _showOverlay = true;
  late PictureEntry _currentPicture;
  late String _caption;

  @override
  void initState() {
    super.initState();
    _currentPicture = widget.picture;
    _caption = widget.picture.caption;
  }

  @override
  void didUpdateWidget(covariant PictureDetailViewerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.picture != widget.picture) {
      _currentPicture = widget.picture;
      _caption = widget.picture.caption;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _resetZoom() {
    _controller.value = Matrix4.identity();
  }

  void _zoomIn() {
    _controller.value = _controller.value.clone()
      ..scaleByDouble(1.5, 1.5, 1.0, 1.0);
  }

  void _zoomOut() {
    _controller.value = _controller.value.clone()
      ..scaleByDouble(0.67, 0.67, 1.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Canvas Interativo de Imagem com Zoom Livre
          GestureDetector(
            onTap: () => setState(() => _showOverlay = !_showOverlay),
            onDoubleTap: _resetZoom,
            child: SizedBox.expand(
              child: InteractiveViewer(
                transformationController: _controller,
                minScale: 0.2,
                maxScale: 10.0,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                clipBehavior: Clip.none,
                child: Center(
                  child: Hero(
                    tag: _currentPicture.id,
                    child: _PictureBankScreenState._buildPictureWidget(
                      _currentPicture.imageData,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Barra Superior com Controles
          if (_showOverlay)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.black87, Colors.transparent],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 8,
                  left: 8,
                  right: 8,
                  bottom: 20,
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        MarkdownPreviewText.cleanMarkdown(_caption),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.zoom_in, color: Colors.white),
                      tooltip: 'Aproximar Zoom',
                      onPressed: _zoomIn,
                    ),
                    IconButton(
                      icon: const Icon(Icons.zoom_out, color: Colors.white),
                      tooltip: 'Afastar Zoom',
                      onPressed: _zoomOut,
                    ),
                    IconButton(
                      icon: const Icon(Icons.restart_alt, color: Colors.white),
                      tooltip: 'Restaurar Tamanho Original',
                      onPressed: _resetZoom,
                    ),
                    if (widget.onJumpToTab != null)
                      IconButton(
                        icon: const Icon(
                          Icons.open_in_browser,
                          color: Colors.white,
                        ),
                        tooltip: 'Ir para Banco de Gravuras',
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onJumpToTab!();
                        },
                      ),
                    if (widget.onEdit != null)
                      IconButton(
                        icon: const Icon(
                          Icons.edit_outlined,
                          color: Colors.white,
                        ),
                        tooltip: 'Editar Gravura',
                        onPressed: () async {
                          final updated = await widget.onEdit!(_currentPicture);
                          if (updated != null && mounted) {
                            setState(() {
                              _currentPicture = updated;
                              _caption = updated.caption;
                            });
                          }
                        },
                      ),
                    if (widget.onDelete != null)
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                        ),
                        tooltip: 'Excluir Gravura',
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Excluir gravura?'),
                              content: const Text(
                                'Tem certeza que deseja remover esta gravura do banco?',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancelar'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red,
                                  ),
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Excluir'),
                                ),
                              ],
                            ),
                          );
                          if (confirm == true && mounted && context.mounted) {
                            widget.onDelete!();
                            Navigator.pop(context);
                          }
                        },
                      ),
                  ],
                ),
              ),
            ),

          // Barra Inferior com Legenda e Tags
          if (_showOverlay)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Colors.black87],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  bottom: MediaQuery.of(context).padding.bottom + 16,
                  top: 24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MarkdownPreviewText(
                      text: _caption,
                      selectable: widget.onCaptionUpdated != null,
                      allowHighlights: widget.onCaptionUpdated != null,
                      onContentUpdated: widget.onCaptionUpdated == null
                          ? null
                          : (updated) async {
                              setState(() => _caption = updated);
                              await widget.onCaptionUpdated!(updated);
                            },
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_currentPicture.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: _currentPicture.tags.map((t) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.accentTeal.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '#$t',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
