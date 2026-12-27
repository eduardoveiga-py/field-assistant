import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/tag_normalizer.dart';

class EmojiCatalogEntry {
  final String emoji;
  final String category;
  final String keywords;

  const EmojiCatalogEntry({
    required this.emoji,
    required this.category,
    required this.keywords,
  });
}

/// Biblioteca offline pesquisável de emojis em PT-BR para títulos e editor rico.
class OfflineEmojiCatalog {
  OfflineEmojiCatalog._();

  static const List<String> categories = [
    'Tudo',
    'Estudo',
    'Ministério',
    'Emoções',
    'Marcadores',
    'Natureza',
  ];

  static const List<EmojiCatalogEntry> entries = [
    // Estudo
    EmojiCatalogEntry(
      emoji: '📖',
      category: 'Estudo',
      keywords: 'biblia livro leitura estudo palavra',
    ),
    EmojiCatalogEntry(
      emoji: '📝',
      category: 'Estudo',
      keywords: 'nota anotacao escrever rascunho texto',
    ),
    EmojiCatalogEntry(
      emoji: '📚',
      category: 'Estudo',
      keywords: 'livros biblioteca pesquisa publicacoes',
    ),
    EmojiCatalogEntry(
      emoji: '🔍',
      category: 'Estudo',
      keywords: 'pesquisa lupa procurar busca detalhe',
    ),
    EmojiCatalogEntry(
      emoji: '💡',
      category: 'Estudo',
      keywords: 'ideia luz perola insight meditacao',
    ),
    EmojiCatalogEntry(
      emoji: '🎓',
      category: 'Estudo',
      keywords: 'ensino aprendizado escola treinamento',
    ),
    EmojiCatalogEntry(
      emoji: '✍️',
      category: 'Estudo',
      keywords: 'escrever redacao discurso esboco',
    ),
    EmojiCatalogEntry(
      emoji: '📜',
      category: 'Estudo',
      keywords: 'pergaminho escritura historia profecia',
    ),
    EmojiCatalogEntry(
      emoji: '🧠',
      category: 'Estudo',
      keywords: 'mente memoria raciocinio conhecimento',
    ),
    EmojiCatalogEntry(
      emoji: '🗂️',
      category: 'Estudo',
      keywords: 'arquivo pasta organizar topico',
    ),
    EmojiCatalogEntry(
      emoji: '🔖',
      category: 'Estudo',
      keywords: 'marcador pagina leitura parar continuar',
    ),
    EmojiCatalogEntry(
      emoji: '🕊️',
      category: 'Estudo',
      keywords: 'paz espirito pomba esperanca',
    ),

    // Ministério
    EmojiCatalogEntry(
      emoji: '🗣️',
      category: 'Ministério',
      keywords: 'falar conversa discurso apresentacao',
    ),
    EmojiCatalogEntry(
      emoji: '🤝',
      category: 'Ministério',
      keywords: 'revisita amizade acordo acolhimento',
    ),
    EmojiCatalogEntry(
      emoji: '🏠',
      category: 'Ministério',
      keywords: 'casa territorio morador porta familia',
    ),
    EmojiCatalogEntry(
      emoji: '🌍',
      category: 'Ministério',
      keywords: 'mundo terra obra globo idioma',
    ),
    EmojiCatalogEntry(
      emoji: '🙏',
      category: 'Ministério',
      keywords: 'oracao fe suplica agradecimento',
    ),
    EmojiCatalogEntry(
      emoji: '❤️',
      category: 'Ministério',
      keywords: 'amor coracao pastoreio carinho compaixao',
    ),
    EmojiCatalogEntry(
      emoji: '🌱',
      category: 'Ministério',
      keywords: 'semente plantar crescer progresso interesse',
    ),
    EmojiCatalogEntry(
      emoji: '🎤',
      category: 'Ministério',
      keywords: 'microfone discurso reuniao parte',
    ),
    EmojiCatalogEntry(
      emoji: '✉️',
      category: 'Ministério',
      keywords: 'carta email mensagem testemunho',
    ),
    EmojiCatalogEntry(
      emoji: '📞',
      category: 'Ministério',
      keywords: 'telefone ligacao contato chamada',
    ),
    EmojiCatalogEntry(
      emoji: '🗺️',
      category: 'Ministério',
      keywords: 'mapa territorio setor ponto referencia',
    ),
    EmojiCatalogEntry(
      emoji: '⛪',
      category: 'Ministério',
      keywords: 'salao reino congregacao reuniao',
    ),

    // Emoções
    EmojiCatalogEntry(
      emoji: '😊',
      category: 'Emoções',
      keywords: 'feliz sorriso alegria simpatico',
    ),
    EmojiCatalogEntry(
      emoji: '😃',
      category: 'Emoções',
      keywords: 'animado empolgado feliz otimo',
    ),
    EmojiCatalogEntry(
      emoji: '🤔',
      category: 'Emoções',
      keywords: 'duvida pensar questao reflexao',
    ),
    EmojiCatalogEntry(
      emoji: '😌',
      category: 'Emoções',
      keywords: 'paz tranquilo consolo alivio',
    ),
    EmojiCatalogEntry(
      emoji: '🙌',
      category: 'Emoções',
      keywords: 'celebrar louvor gratidao vitoria',
    ),
    EmojiCatalogEntry(
      emoji: '👏',
      category: 'Emoções',
      keywords: 'parabens palmas incentivo elogio',
    ),
    EmojiCatalogEntry(
      emoji: '💪',
      category: 'Emoções',
      keywords: 'forca perseveranca coragem vigor',
    ),
    EmojiCatalogEntry(
      emoji: '🥺',
      category: 'Emoções',
      keywords: 'comovido ternura sensivel',
    ),
    EmojiCatalogEntry(
      emoji: '😢',
      category: 'Emoções',
      keywords: 'tristeza lagrima luto consolar',
    ),
    EmojiCatalogEntry(
      emoji: '🙏',
      category: 'Emoções',
      keywords: 'suplica oracao reverencia',
    ),

    // Marcadores & Alertas
    EmojiCatalogEntry(
      emoji: '✅',
      category: 'Marcadores',
      keywords: 'concluido check feito certo sim',
    ),
    EmojiCatalogEntry(
      emoji: '⭐',
      category: 'Marcadores',
      keywords: 'estrela favorito destaque importante',
    ),
    EmojiCatalogEntry(
      emoji: '📌',
      category: 'Marcadores',
      keywords: 'fixar alfinete pin lembrar',
    ),
    EmojiCatalogEntry(
      emoji: '🔥',
      category: 'Marcadores',
      keywords: 'zelo urgente foco destaque',
    ),
    EmojiCatalogEntry(
      emoji: '⚠️',
      category: 'Marcadores',
      keywords: 'alerta cuidado atencao aviso',
    ),
    EmojiCatalogEntry(
      emoji: '❓',
      category: 'Marcadores',
      keywords: 'pergunta duvida interrogar',
    ),
    EmojiCatalogEntry(
      emoji: '❗',
      category: 'Marcadores',
      keywords: 'atencao enfase ponto importante',
    ),
    EmojiCatalogEntry(
      emoji: '🎯',
      category: 'Marcadores',
      keywords: 'meta alvo objetivo foco',
    ),
    EmojiCatalogEntry(
      emoji: '📅',
      category: 'Marcadores',
      keywords: 'data agenda calendario compromisso',
    ),
    EmojiCatalogEntry(
      emoji: '⏰',
      category: 'Marcadores',
      keywords: 'horario relogio tempo prazo',
    ),
    EmojiCatalogEntry(
      emoji: '➡️',
      category: 'Marcadores',
      keywords: 'seta proximo continuar passo',
    ),
    EmojiCatalogEntry(
      emoji: '🔹',
      category: 'Marcadores',
      keywords: 'marcador ponto item topico',
    ),

    // Natureza
    EmojiCatalogEntry(
      emoji: '☀️',
      category: 'Natureza',
      keywords: 'sol dia luz manha claro',
    ),
    EmojiCatalogEntry(
      emoji: '🌅',
      category: 'Natureza',
      keywords: 'amanhecer esperanca novo dia',
    ),
    EmojiCatalogEntry(
      emoji: '🌿',
      category: 'Natureza',
      keywords: 'folha natureza paz renovacao',
    ),
    EmojiCatalogEntry(
      emoji: '🌊',
      category: 'Natureza',
      keywords: 'agua rio barco solimoes amazonia',
    ),
    EmojiCatalogEntry(
      emoji: '🌈',
      category: 'Natureza',
      keywords: 'arco iris promessa pacto',
    ),
    EmojiCatalogEntry(
      emoji: '⛰️',
      category: 'Natureza',
      keywords: 'montanha firmeza solido',
    ),
    EmojiCatalogEntry(
      emoji: '🌾',
      category: 'Natureza',
      keywords: 'colheita campo trigo seara',
    ),
    EmojiCatalogEntry(
      emoji: '🌳',
      category: 'Natureza',
      keywords: 'arvore vida fruto raiz',
    ),
  ];
}

/// Insere [emoji] exatamente na posição do cursor de [controller],
/// mantendo seleção/cursor consistentes tanto em títulos quanto no editor rico.
void insertEmojiIntoController(
  TextEditingController controller,
  String emoji, {
  VoidCallback? onChanged,
}) {
  final text = controller.text;
  final sel = controller.selection;
  final start = (sel.isValid ? sel.start : text.length).clamp(0, text.length);
  final end = (sel.isValid ? sel.end : text.length).clamp(start, text.length);
  final nextText = text.replaceRange(start, end, emoji);
  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: start + emoji.length),
  );
  onChanged?.call();
}

/// Abre seletor offline de emojis categorizado e pesquisável em PT-BR.
Future<String?> showEmojiPickerDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => const _EmojiPickerDialog(),
  );
}

class _EmojiPickerDialog extends StatefulWidget {
  const _EmojiPickerDialog();

  @override
  State<_EmojiPickerDialog> createState() => _EmojiPickerDialogState();
}

class _EmojiPickerDialogState extends State<_EmojiPickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = 'Tudo';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = AppTheme.primaryColor(context);
    final query = TagNormalizer.stripAccents(_searchCtrl.text.trim())
        .toLowerCase();

    final filtered = OfflineEmojiCatalog.entries.where((e) {
      if (_selectedCategory != 'Tudo' && e.category != _selectedCategory) {
        return false;
      }
      if (query.isEmpty) return true;
      return e.keywords.contains(query) ||
          TagNormalizer.stripAccents(e.category)
              .toLowerCase()
              .contains(query) ||
          e.emoji == query;
    }).toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  Icon(Icons.emoji_emotions_outlined, size: 20, color: primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Inserir Emoji',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(ctxPop(context)).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: TextField(
                key: const Key('input_emoji_search'),
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Pesquisar emoji (ex: biblia, coracao, estrela)...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  for (final cat in OfflineEmojiCatalog.categories)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(
                          cat,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _selectedCategory == cat,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) =>
                            setState(() => _selectedCategory = cat),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(
                      child: Text(
                        'Nenhum emoji encontrado.',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 52,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                          ),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, idx) {
                        final item = filtered[idx];
                        return InkWell(
                          key: Key('emoji_item_${item.emoji}'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => Navigator.of(context).pop(item.emoji),
                          child: Center(
                            child: Text(
                              item.emoji,
                              style: const TextStyle(fontSize: 24),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  BuildContext ctxPop(BuildContext context) => context;
}

/// Botão compacto acoplável ao `suffixIcon` de campos de título para inserir emojis.
class EmojiFieldButton extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback? onChanged;

  const EmojiFieldButton({super.key, required this.controller, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: key == null ? const Key('btn_title_emoji_picker') : null,
      tooltip: 'Inserir emoji no título',
      icon: const Icon(Icons.emoji_emotions_outlined, size: 19),
      onPressed: () async {
        final picked = await showEmojiPickerDialog(context);
        if (picked != null) {
          insertEmojiIntoController(controller, picked, onChanged: onChanged);
        }
      },
    );
  }
}
