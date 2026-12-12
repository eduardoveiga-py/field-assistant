import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_theme.dart';
import '../../core/tag_normalizer.dart';
import '../../picture_bank/picture_entry_model.dart';
import '../../references/app_reference.dart';
import '../providers.dart';
import '../widgets/markdown_preview_text.dart';
import '../widgets/rich_formatted_editing_controller.dart';
import '../widgets/rich_markdown_toolbar.dart';
import '../widgets/searchable_select.dart';
import '../widgets/tag_input_with_suggestions.dart';

part 'picture_bank/picture_detail_viewer_screen.dart';
part 'picture_bank/picture_editor_sheet.dart';

/// Tela da Aba "Banco de Gravuras" do Field Assistant.
/// Galeria visual com pesquisa, filtros por tags e visualizador maximizado
/// em tela cheia com zoom interativo contínuo (pinch-to-zoom e pan livre).
class PictureBankScreen extends ConsumerStatefulWidget {
  const PictureBankScreen({super.key});

  @override
  ConsumerState<PictureBankScreen> createState() => _PictureBankScreenState();
}

class _PictureBankScreenState extends ConsumerState<PictureBankScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedTag = 'Todos';
  List<PictureEntry> _pictures = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPictures();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPictures() async {
    final db = ref.read(repositoryProvider).db;
    final pics = await PictureBankManager.loadPictures(db);
    if (mounted) {
      setState(() {
        _pictures = pics;
        _isLoading = false;
      });
    }
  }

  List<PictureEntry> get _filteredPictures {
    final query = _searchController.text.trim().toLowerCase();
    return _pictures.where((p) {
      final matchesQuery =
          query.isEmpty ||
          p.caption.toLowerCase().contains(query) ||
          p.tags.any((t) => t.toLowerCase().contains(query));
      final matchesTag =
          _selectedTag == 'Todos' ||
          p.tags.any((t) => t.toLowerCase() == _selectedTag.toLowerCase());
      return matchesQuery && matchesTag;
    }).toList();
  }

  Set<String> get _availableTags {
    final tags = <String>{'Todos'};
    for (final p in _pictures) {
      for (final t in p.tags) {
        if (t.trim().isNotEmpty) tags.add(t.trim());
      }
    }
    return tags;
  }

  Future<void> _showAddPictureModal() => _showPictureEditorModal();

  Future<PictureEntry?> _showPictureEditorModal({
    PictureEntry? existing,
  }) async {
    final savedEntry = await showModalBottomSheet<PictureEntry>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _PictureEditorSheet(existing: existing),
    );
    if (savedEntry == null) return null;

    final db = ref.read(repositoryProvider).db;
    await PictureBankManager.savePicture(db, savedEntry);
    await _loadPictures();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing != null
                ? 'Gravura atualizada com sucesso!'
                : 'Gravura salva no banco com sucesso!',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
    return savedEntry;
  }

  void _openPictureViewer(PictureEntry picture) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PictureDetailViewerScreen(
          picture: picture,
          onEdit: (current) => _showPictureEditorModal(existing: current),
          onCaptionUpdated: (updated) async {
            final db = ref.read(repositoryProvider).db;
            await PictureBankManager.savePicture(
              db,
              picture.copyWith(caption: updated, updatedAt: DateTime.now()),
            );
            await _loadPictures();
          },
          onDelete: () async {
            final db = ref.read(repositoryProvider).db;
            await PictureBankManager.deletePicture(db, picture.id);
            await _loadPictures();
          },
        ),
      ),
    );
  }

  void _showThumbnailOptions(PictureEntry picture) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Abrir gravura'),
              onTap: () {
                Navigator.pop(ctx);
                _openPictureViewer(picture);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Editar gravura'),
              onTap: () {
                Navigator.pop(ctx);
                _showPictureEditorModal(existing: picture);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text(
                'Excluir gravura',
                style: TextStyle(color: Colors.red),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeletePicture(picture);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeletePicture(PictureEntry picture) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir gravura'),
        content: const Text(
          'Deseja excluir esta gravura do banco de gravuras?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final db = ref.read(repositoryProvider).db;
    await PictureBankManager.deletePicture(db, picture.id);
    await _loadPictures();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Gravura excluída.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final crossAxisCount = width < 600 ? 2 : (width < 1000 ? 3 : 4);
    final filtered = _filteredPictures;
    final allTags = _availableTags.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.photo_library, color: AppTheme.accentTeal),
            SizedBox(width: 10),
            Text('Banco de Gravuras'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Recarregar Gravuras',
            onPressed: _loadPictures,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.accentTeal,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_photo_alternate),
        label: const Text('Adicionar Foto'),
        onPressed: _showAddPictureModal,
      ),
      body: Column(
        children: [
          // Barra de Pesquisa
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Buscar por legenda ou tag...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),

          // Chips de Tags Horizontais
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: allTags.length,
              separatorBuilder: (c, i) => const SizedBox(width: 8),
              itemBuilder: (c, i) {
                final tag = allTags[i];
                final isSelected = _selectedTag == tag;
                return ChoiceChip(
                  label: Text(tag == 'Todos' ? 'Todos' : '#$tag'),
                  selected: isSelected,
                  selectedColor: AppTheme.accentTeal.withValues(alpha: 0.2),
                  onSelected: (val) {
                    setState(() => _selectedTag = tag);
                  },
                );
              },
            ),
          ),

          const SizedBox(height: 8),

          // Grade de Fotos
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.photo_library_outlined,
                          size: 64,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Nenhuma gravura encontrada',
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.only(
                      left: 14,
                      right: 14,
                      top: 8,
                      bottom: 80,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 0.82,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, idx) {
                      final pic = filtered[idx];
                      return Card(
                        elevation: 2,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: InkWell(
                          onTap: () => _openPictureViewer(pic),
                          onLongPress: () => _showThumbnailOptions(pic),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Imagem Miniatura + Menu 3 pontos no canto superior direito
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Container(
                                      width: double.infinity,
                                      color: isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF1F5F9),
                                      child: _buildPictureWidget(pic.imageData),
                                    ),
                                    Positioned(
                                      top: 6,
                                      right: 6,
                                      child: Material(
                                        color: Colors.black.withValues(
                                          alpha: 0.62,
                                        ),
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child:
                                            SearchablePopupMenuButton<String>(
                                              key: Key(
                                                'btn_picture_menu_${pic.id}',
                                              ),
                                              tooltip: 'Opções da gravura',
                                              menuTitle: 'Opções da gravura',
                                              padding: EdgeInsets.zero,
                                              onSelected: (action) {
                                                if (action == 'view') {
                                                  _openPictureViewer(pic);
                                                } else if (action == 'edit') {
                                                  _showPictureEditorModal(
                                                    existing: pic,
                                                  );
                                                } else if (action == 'delete') {
                                                  _confirmDeletePicture(pic);
                                                }
                                              },
                                              itemBuilder: (ctx) => const [
                                                PopupMenuItem<String>(
                                                  value: 'view',
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        Icons.fullscreen,
                                                        size: 18,
                                                      ),
                                                      SizedBox(width: 8),
                                                      Text('Visualizar'),
                                                    ],
                                                  ),
                                                ),
                                                PopupMenuItem<String>(
                                                  value: 'edit',
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        Icons.edit_outlined,
                                                        size: 18,
                                                        color:
                                                            AppTheme.accentTeal,
                                                      ),
                                                      SizedBox(width: 8),
                                                      Text('Editar'),
                                                    ],
                                                  ),
                                                ),
                                                PopupMenuItem<String>(
                                                  value: 'delete',
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        Icons.delete_outline,
                                                        size: 18,
                                                        color: Colors.redAccent,
                                                      ),
                                                      SizedBox(width: 8),
                                                      Text(
                                                        'Excluir',
                                                        style: TextStyle(
                                                          color:
                                                              Colors.redAccent,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                              child: const SizedBox(
                                                width: 32,
                                                height: 32,
                                                child: Icon(
                                                  Icons.more_vert,
                                                  color: Colors.white,
                                                  size: 18,
                                                ),
                                              ),
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // Legenda e Tags
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    MarkdownPreviewText(
                                      text: pic.caption,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (pic.tags.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        pic.tags.map((t) => '#$t').join(' '),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.accentTeal,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static Widget _buildPictureWidget(String data) {
    if (data.startsWith('data:image')) {
      try {
        final commaIdx = data.indexOf(',');
        final bytes = base64Decode(data.substring(commaIdx + 1));
        return Image.memory(bytes, fit: BoxFit.cover);
      } catch (_) {}
    } else if (data.startsWith('http')) {
      return Image.network(
        data,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) =>
            const Center(child: Icon(Icons.broken_image, color: Colors.grey)),
      );
    } else if (data.startsWith('assets/')) {
      return Container(
        color: const Color(0xFF0F172A),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.landscape, size: 48, color: AppTheme.accentTeal),
              const SizedBox(height: 6),
              Text(
                data.split('/').last.replaceAll('.png', ''),
                style: const TextStyle(color: Colors.white70, fontSize: 11),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    } else if (!kIsWeb) {
      final file = File(data);
      if (file.existsSync()) {
        return Image.file(file, fit: BoxFit.cover);
      }
    }
    return const Center(child: Icon(Icons.image, size: 40, color: Colors.grey));
  }
}
