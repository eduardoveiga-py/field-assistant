import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart' show GZipDecoder;
import 'package:drift/drift.dart' as drift show Value;
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart' show ByteData, rootBundle;

import '../../database/app_database.dart';
import '../../sync/synced_kv_bridge.dart';
import '../app_logger.dart';
import '../tag_normalizer.dart';

class SpellcheckIssue {
  final int start;
  final int end;
  final String word;
  final List<String> suggestions;

  const SpellcheckIssue({
    required this.start,
    required this.end,
    required this.word,
    required this.suggestions,
  });
}

/// Corretor ortográfico automático 100% offline para PT-BR + vocabulário bíblico/teocrático.
///
/// Características:
/// - Base principal com +335.000 palavras e conjugações PT-BR (MIT `fserb/pt-br`,
///   carregada de `assets/spellcheck/pt_br_words.txt.gz`) + léxico teocrático embutido.
/// - Reconhecimento morfológico completo de flexões nominais (`-s`, `-es`, `-ões`, `-ães`,
///   `-ãos`, `-ais/-éis/-óis/-is`, feminino `-a/-esa/-ora`, `-mente`, `-íssimo`, `-inho`),
///   enclíticos (`fazê-lo`, `lembrar-se`) e radicais verbais (`-ar`, `-er`, `-ir`).
/// - Sugestões rápidas (<1 ms) por acentuação, edições Norvig nível 1, variações fonéticas
///   PT-BR (`ss/ç/c/s`, `x/ch`, `j/g`, `qu/k`) e ranqueamento por frequência ICF.
/// - Ignora URLs, hashtags `#...`, referências bíblicas (`83:18`), siglas maiúsculas,
///   ortografia Ticuna (`ü`, palavras cadastradas) e nomes próprios iniciados em maiúscula.
class PtBrSpellcheckService {
  PtBrSpellcheckService._();

  static final PtBrSpellcheckService instance = PtBrSpellcheckService._();

  static const String kvKeyCustomDict = 'spellcheck_custom_dict_v1';
  static const String assetDictPath = 'assets/spellcheck/pt_br_words.txt.gz';

  final Set<String> _customWords = <String>{};
  final Set<String> _loadedWords = <String>{};
  final List<String> _commonRankedWords = <String>[];
  final Map<String, int> _wordFrequencyRank = <String, int>{};
  final Map<String, List<String>> _suggestCache = <String, List<String>>{};
  final ValueNotifier<int> dictVersionNotifier = ValueNotifier<int>(0);
  Future<void>? _baseLoadFuture;
  bool _baseLoaded = false;
  AppDatabase? _boundDb;
  StreamSubscription<String>? _remoteKvSub;

  void _ensureRemoteListener() {
    _remoteKvSub ??= SyncedKvBridge.onRemoteKeyApplied.listen((key) {
      if (key == kvKeyCustomDict && _boundDb != null) {
        unawaited(loadCustomDictionary(_boundDb!));
      }
    });
  }

  /// Cancela inscrições internas de ciclo de vida caso necessário.
  Future<void> dispose() async {
    await _remoteKvSub?.cancel();
    _remoteKvSub = null;
    _boundDb = null;
  }

  int get dictVersion => dictVersionNotifier.value;
  bool get isBaseLoaded => _baseLoaded;

  void _bumpDictVersion() {
    _suggestCache.clear();
    dictVersionNotifier.value = dictVersionNotifier.value + 1;
  }

  static const Map<String, List<String>> _explicitTypos = {
    'voce': ['você'],
    'voces': ['vocês'],
    'nao': ['não'],
    'entao': ['então'],
    'tambem': ['também'],
    'ate': ['até'],
    'ja': ['já'],
    'so': ['só'],
    'la': ['lá'],
    'eh': ['é'],
    'sao': ['são'],
    'estao': ['estão'],
    'serao': ['serão'],
    'amanha': ['amanhã'],
    'biblia': ['bíblia'],
    'biblico': ['bíblico'],
    'biblica': ['bíblica'],
    'jeova': ['Jeová'],
    'oracao': ['oração'],
    'oracoes': ['orações'],
    'coracao': ['coração'],
    'coracoes': ['corações'],
    'licao': ['lição'],
    'licoes': ['lições'],
    'reuniao': ['reunião'],
    'reunioes': ['reuniões'],
    'congregacao': ['congregação'],
    'publicacao': ['publicação'],
    'publicacoes': ['publicações'],
    'anciao': ['ancião'],
    'anciaos': ['anciãos'],
    'irmao': ['irmão'],
    'irmaos': ['irmãos'],
    'irma': ['irmã'],
    'irmas': ['irmãs'],
    'territorio': ['território'],
    'fe': ['fé'],
    'espirito': ['espírito'],
    'proposito': ['propósito'],
    'salvacao': ['salvação'],
    'consolacao': ['consolação'],
    'explicacao': ['explicação'],
    'aplicacao': ['aplicação'],
    'meditacao': ['meditação'],
    'reflexao': ['reflexão'],
    'conclusao': ['conclusão'],
    'introducao': ['introdução'],
    'caza': ['casa'],
    'faser': ['fazer'],
    'fazerem': ['fazerem'],
    'presisar': ['precisar'],
    'presisa': ['precisa'],
    'presiso': ['preciso'],
    'exeplo': ['exemplo'],
    'ecemplo': ['exemplo'],
    'obejetivo': ['objetivo'],
    'conhesimento': ['conhecimento'],
    'conhesido': ['conhecido'],
    'nescessario': ['necessário'],
    'necessario': ['necessário'],
    'nescessaria': ['necessária'],
    'necessaria': ['necessária'],
    'intender': ['entender'],
    'comesso': ['começo'],
    'comecar': ['começar'],
    'comeco': ['começo'],
    'comessar': ['começar'],
    'consiguir': ['conseguir'],
    'cosiguir': ['conseguir'],
    'simplemente': ['simplesmente'],
    'problmea': ['problema'],
    'poblema': ['problema'],
    'vc': ['você'],
    'pq': ['porque'],
    'tb': ['também'],
    'tbm': ['também'],
    'qnd': ['quando'],
    'hj': ['hoje'],
    'obg': ['obrigado'],
    'mto': ['muito'],
    'td': ['tudo'],
    'q': ['que'],
    'beneficio': ['benefício'],
    'inicio': ['início'],
    'pagina': ['página'],
    'paginas': ['páginas'],
    'titulo': ['título'],
    'titulos': ['títulos'],
    'area': ['área'],
    'areas': ['áreas'],
    'unico': ['único'],
    'unica': ['única'],
    'ultimo': ['último'],
    'ultima': ['última'],
    'proximo': ['próximo'],
    'proxima': ['próxima'],
    'numero': ['número'],
    'numeros': ['números'],
    'facil': ['fácil'],
    'dificil': ['difícil'],
    'util': ['útil'],
    'impossivel': ['impossível'],
    'possivel': ['possível'],
    'incrivel': ['incrível'],
    'historia': ['história'],
    'memoria': ['memória'],
    'familia': ['família'],
    'paciencia': ['paciência'],
    'esperanca': ['esperança'],
    'sabedoria': ['sabedoria'],
    'justica': ['justiça'],
    'graca': ['graça'],
    'bencao': ['bênção'],
    'bencaos': ['bênçãos'],
    'perdao': ['perdão'],
    'entendimento': ['entendimento'],
    'pregação': ['pregação'],
    'pregacao': ['pregação'],
  };

  static final Set<String> _baseDictionary = {
    // Artigos, pronomes, preposições, conjunções, advérbios
    'o', 'a', 'os', 'as', 'um', 'uma', 'uns', 'umas', 'de', 'da', 'do', 'das',
    'dos', 'em', 'na', 'no', 'nas', 'nos', 'por', 'para', 'pra', 'com', 'sem',
    'sob', 'sobre', 'entre', 'até', 'após', 'desde', 'contra', 'perante', 'e',
    'ou', 'mas', 'porém', 'contudo', 'todavia', 'portanto', 'porque', 'pois',
    'como', 'quando', 'onde', 'que', 'quem', 'qual', 'quais', 'cujo', 'cuja',
    'se', 'não', 'sim', 'já', 'ainda', 'sempre', 'nunca', 'jamais', 'hoje',
    'ontem', 'amanhã', 'agora', 'depois', 'antes', 'logo', 'cedo', 'tarde',
    'aqui', 'ali', 'lá', 'aí', 'cá', 'longe', 'perto', 'dentro', 'fora',
    'acima', 'abaixo', 'muito', 'muita', 'muitos', 'muitas', 'pouco', 'pouca',
    'poucos', 'poucas', 'mais', 'menos', 'bem', 'mal', 'melhor', 'pior',
    'tão', 'tanto', 'tanta', 'tudo', 'nada', 'algo', 'alguém', 'ninguém',
    'todo', 'toda', 'todos', 'todas', 'cada', 'outro', 'outra', 'outros',
    'outras', 'mesmo', 'mesma', 'mesmos', 'mesmas', 'próprio', 'própria',
    'eu', 'tu', 'ele', 'ela', 'nós', 'vós', 'eles', 'elas', 'você', 'vocês',
    'me', 'mim', 'comigo', 'te', 'ti', 'contigo', 'lhe', 'lhes', 'vos',
    'meu', 'minha', 'meus', 'minhas', 'seu', 'sua', 'seus', 'suas', 'nosso',
    'nossa', 'nossos', 'nossas', 'este', 'esta', 'estes', 'estas', 'isto',
    'esse', 'essa', 'esses', 'essas', 'isso', 'aquele', 'aquela', 'aqueles',
    'aquelas', 'aquilo', 'também', 'apenas', 'somente', 'só', 'talvez',
    'certamente', 'realmente', 'principalmente', 'especialmente', 'inclusive',
    'além', 'apesar', 'durante', 'enquanto', 'embora', 'conforme', 'segundo',
    'através', 'junto', 'assim', 'então', 'desse', 'dessa', 'disso', 'deste',
    'desta', 'disto', 'nesse', 'nessa', 'nisso', 'neste', 'nesta', 'nisto',
    'pelo', 'pela', 'pelos', 'pelas', 'ao', 'aos', 'à', 'às', 'num', 'numa',

    // Numerais comuns
    'zero', 'dois', 'duas', 'três', 'quatro', 'cinco', 'seis', 'sete',
    'oito', 'nove', 'dez', 'onze', 'doze', 'vinte', 'trinta', 'cem', 'mil',
    'primeiro', 'primeira', 'segunda', 'terceiro', 'terceira',

    // Verbos essenciais e irregulares
    'ser', 'é', 'era', 'foi', 'foram', 'seja', 'sejam', 'será', 'serão',
    'sou', 'somos', 'são', 'sendo', 'sido', 'estar', 'está', 'estão',
    'estava', 'estavam', 'esteve', 'estiveram', 'esteja', 'estará', 'estou',
    'estamos', 'ter', 'tem', 'têm', 'tinha', 'teve', 'tiveram', 'tenho',
    'temos', 'tenha', 'terá', 'terão', 'haver', 'há', 'havia', 'houve',
    'fazer', 'faz', 'faço', 'fazemos', 'fez', 'fizeram', 'fazia', 'fará',
    'ir', 'vai', 'vão', 'vou', 'vamos', 'ia', 'iam', 'irá', 'irão',
    'vir', 'vem', 'vêm', 'vim', 'veio', 'vieram', 'vinha', 'virá',
    'poder', 'pode', 'podem', 'posso', 'podemos', 'pôde', 'podia', 'poderá',
    'querer', 'quer', 'querem', 'quero', 'queremos', 'quis', 'queria',
    'dizer', 'diz', 'dizem', 'digo', 'disse', 'disseram', 'dizia', 'dirá',
    'dar', 'dá', 'dão', 'dou', 'deu', 'deram', 'dava', 'dará', 'dado',
    'ver', 'vê', 'veem', 'vejo', 'viu', 'viram', 'via', 'verá', 'visto',
    'saber', 'sabe', 'sabem', 'sei', 'sabemos', 'soube', 'sabia', 'saberá',
    'dever', 'deve', 'devem', 'devo', 'devemos', 'devia', 'deverá',
    'ficar', 'fica', 'ficam', 'ficou', 'ficaram', 'ficará', 'fique',
    'ler', 'lê', 'leem', 'leio', 'lemos', 'leu', 'leram', 'lendo', 'lido',
    'crer', 'crê', 'creem', 'creio', 'cremos', 'creu', 'creram', 'crido',
    'ouvir', 'ouve', 'ouvem', 'ouço', 'ouvimos', 'ouviu', 'ouvindo', 'ouvido',
    'pedir', 'pede', 'pedem', 'peço', 'pediu', 'pedindo', 'pedido',
    'trazer', 'traz', 'trazem', 'trago', 'trouxe', 'trouxeram', 'trará',
    'pôr', 'põe', 'põem', 'ponho', 'pôs', 'puseram', 'posto',
    'sair', 'sai', 'saem', 'saio', 'saiu', 'saíram', 'saindo',
    'cair', 'cai', 'caem', 'caiu', 'caíram',
    'seguir', 'segue', 'seguem', 'sigo', 'seguiu', 'seguindo', 'seguido',
    'conseguir', 'consegue', 'conseguem', 'consigo', 'conseguiu',
    'parecer', 'parece', 'parecem', 'parecia', 'pareceu',
    'acontecer', 'acontece', 'acontecem', 'aconteceu',
    'existir', 'existe', 'existem', 'existia', 'existiu',
    'sentir', 'sente', 'sentem', 'sinto', 'sentiu', 'sentido',
    'permitir', 'permite', 'permitem', 'permitiu', 'permitido',
    'escrever', 'escreve', 'escrevem', 'escrevo', 'escreveu', 'escrito',
    'viver', 'vive', 'vivem', 'vivo', 'vivemos', 'viveu', 'vivendo', 'vivido',
    'morrer', 'morre', 'morrem', 'morreu', 'morto',
    'nascer', 'nasce', 'nascem', 'nasceu', 'nascido',
    'crescer', 'cresce', 'crescem', 'cresceu',
    'conhecer', 'conhece', 'conhecem', 'conheço', 'conheceu', 'conhecido',
    'entender', 'entende', 'entendem', 'entendo', 'entendeu', 'entendido',
    'aprender', 'aprende', 'aprendem', 'aprendi', 'aprendeu', 'aprendido',
    'responder', 'responde', 'respondem', 'respondeu', 'respondido',
    'compreender', 'compreende', 'compreendeu', 'compreendido',
    'escolher', 'escolhe', 'escolheu', 'escolhido',

    // Substantivos e adjetivos gerais PT-BR
    'pessoa', 'pessoas', 'vida', 'vidas', 'tempo', 'tempos', 'dia', 'dias',
    'noite', 'noites', 'semana', 'semanas', 'mês', 'meses', 'ano', 'anos',
    'hora', 'horas', 'minuto', 'minutos', 'momento', 'momentos', 'vez', 'vezes',
    'casa', 'casas', 'lugar', 'lugares', 'mundo', 'terra', 'céu', 'céus',
    'água', 'águas', 'fogo', 'vento', 'luz', 'trevas', 'caminho', 'caminhos',
    'porta', 'portas', 'cidade', 'cidades', 'país', 'povo', 'povos', 'nação',
    'nações', 'família', 'famílias', 'pai', 'mãe', 'filho', 'filha', 'filhos',
    'filhas', 'irmão', 'irmã', 'irmãos', 'irmãs', 'amigo', 'amiga', 'amigos',
    'amigas', 'homem', 'homens', 'mulher', 'mulheres', 'criança', 'crianças',
    'jovem', 'jovens', 'livro', 'livros', 'página', 'páginas', 'palavra',
    'palavras', 'texto', 'textos', 'versículo', 'versículos', 'capítulo',
    'capítulos', 'título', 'títulos', 'nota', 'notas', 'assunto', 'assuntos',
    'tema', 'temas', 'ideia', 'ideias', 'ponto', 'pontos', 'exemplo',
    'exemplos', 'questão', 'questões', 'pergunta', 'perguntas', 'resposta',
    'respostas', 'problema', 'problemas', 'solução', 'soluções', 'objetivo',
    'objetivos', 'meta', 'metas', 'plano', 'planos', 'projeto', 'projetos',
    'tarefa', 'tarefas', 'trabalho', 'estudo', 'estudos', 'leitura', 'leituras',
    'conhecimento', 'sabedoria', 'verdade', 'verdades', 'amor', 'paz',
    'alegria', 'paciência', 'bondade', 'benignidade', 'fé', 'brandura',
    'domínio', 'esperança', 'justiça', 'misericórdia', 'compaixão', 'perdão',
    'graça', 'bênção', 'bênçãos', 'promessa', 'promessas', 'profecia',
    'profecias', 'salvação', 'eterna', 'eterno', 'reino', 'rei',
    'sacerdote', 'servo', 'servos', 'anjo', 'anjos', 'espírito', 'alma',
    'mente', 'coração', 'corações', 'corpo', 'mão', 'mãos', 'olho', 'olhos',
    'voz', 'nome', 'nomes', 'obra', 'obras', 'serviço', 'ministério',
    'pregação', 'revisita', 'revisitas', 'campo', 'território', 'territórios',
    'mapa', 'mapas', 'contato', 'contatos', 'endereço', 'endereços', 'telefone',
    'mensagem', 'mensagens', 'carta', 'cartas', 'ata', 'atas', 'pauta',
    'reunião', 'reuniões', 'assembleia', 'congresso', 'congregação',
    'ancião', 'anciãos', 'superintendente', 'pioneiro', 'pioneira', 'pioneiros',
    'publicador', 'publicadora', 'publicadores', 'estudante', 'estudantes',
    'publicação', 'publicações', 'brochura', 'brochuras', 'revista', 'revistas',
    'vídeo', 'vídeos', 'áudio', 'imagem', 'imagens', 'gravura', 'gravuras',
    'documento', 'documentos', 'recurso', 'recursos', 'arquivo', 'arquivos',
    'novo', 'nova', 'novos', 'novas', 'velho', 'velha', 'bom', 'boa', 'bons',
    'boas', 'grande', 'grandes', 'pequeno', 'pequena', 'pequenos', 'pequenas',
    'alto', 'alta', 'baixo', 'baixa', 'forte', 'fortes', 'fraco', 'fraca',
    'fiel', 'fiéis', 'santo', 'santa', 'santos', 'justo', 'justa', 'claro',
    'clara', 'simples', 'fácil', 'fáceis', 'difícil', 'difíceis', 'útil',
    'úteis', 'possível', 'impossível', 'necessário', 'necessária', 'importante',
    'importantes', 'principal', 'principais', 'especial', 'especiais',
    'verdadeiro', 'verdadeira', 'único', 'única', 'último', 'última',
    'próximo', 'próxima', 'anterior', 'atual', 'gerais', 'geral', 'pessoal',
    'pessoais', 'local', 'locais', 'completo', 'completa', 'livre', 'livres',
    'aberto', 'aberta', 'fechado', 'fechada', 'rápido', 'rápida', 'lento',
    'certo', 'certa', 'errado', 'errada', 'seguro', 'segura', 'feliz',
    'felizes', 'triste', 'tristes', 'calmo', 'calma', 'sincero', 'sincera',
    'humilde', 'humildes', 'ativo', 'ativa', 'antigo', 'antiga', 'moderno',
    'moderna', 'visual', 'offline', 'online',

    // Vocabulário bíblico, livros e teocrático
    'jeová', 'deus', 'jesus', 'cristo', 'messias', 'bíblia', 'bíblico',
    'bíblica', 'bíblicos', 'bíblicas', 'escrituras', 'evangelho', 'testamento',
    'oração', 'orações', 'salmo', 'salmos', 'provérbios', 'gênesis',
    'êxodo', 'levítico', 'números', 'deuteronômio', 'josué', 'juízes', 'rute',
    'samuel', 'reis', 'crônicas', 'esdras', 'neemias', 'ester', 'jó',
    'eclesiastes', 'cântico', 'isaías', 'jeremias', 'lamentações', 'ezequiel',
    'daniel', 'oseias', 'joel', 'amós', 'obadias', 'jonas', 'miqueias',
    'naum', 'habacuque', 'sofonias', 'ageu', 'zacarias', 'malaquias',
    'mateus', 'marcos', 'lucas', 'joão', 'atos', 'romanos', 'coríntios',
    'gálatas', 'efésios', 'filipenses', 'colossenses', 'tessalonicenses',
    'timóteo', 'tito', 'filêmon', 'hebreus', 'tiago', 'pedro', 'judas',
    'apocalipse', 'revelação', 'adão', 'eva', 'noé', 'abraão', 'isaque',
    'jacó', 'josé', 'moisés', 'davi', 'salomão', 'elias', 'eliseu', 'paulo',
    'maria', 'marta', 'lázaro', 'israel', 'jerusalém', 'galileia', 'belém',
    'nazaré', 'egito', 'babilônia', 'paraíso', 'ressurreição', 'resgate',
    'milagre', 'milagres', 'parábola', 'parábolas', 'discípulo', 'discípulos',
    'apóstolo', 'apóstolos', 'profeta', 'profetas', 'aliança', 'templo',
    'altar', 'sacrifício', 'adoração', 'batismo', 'congregacional',
    'teocrático', 'teocrática', 'escola', 'sentinela', 'despertai', 'betel',
    'ticuna', 'português', 'espanhol', 'inglês', 'tradutor', 'tradução',
    'idioma', 'idiomas', 'glossário', 'vocabulário', 'dicionário', 'área',
    'áreas', 'seção', 'seções', 'lição', 'lições', 'comentário', 'comentários',
    'aplicação', 'explicação', 'conclusão', 'introdução', 'resumo', 'esboço',
    'discurso', 'apresentação', 'ilustração', 'ilustrações', 'destaque',
    'destaques', 'pesquisa', 'pesquisas', 'consolo', 'apoio', 'visita',
    'visitas', 'pastoreio', 'consideração', 'meditação', 'reflexão', 'foco',
    'atenção', 'cuidado', 'aviso', 'alerta', 'dica', 'informação',
    'informações', 'detalhe', 'detalhes', 'lista', 'tabela', 'cartão',
    'capa', 'cor', 'cores', 'fonte', 'tamanho', 'margem', 'alinhamento',
    'centro', 'esquerda', 'direita', 'justificado', 'marcador', 'numeração',
    'botão', 'menu', 'tela', 'painel', 'editor', 'leitor', 'ajuste', 'ajustes',
    'configuração', 'configurações', 'backup', 'sincronização', 'nuvem',
    'conta', 'contas', 'email', 'correio', 'senha', 'chave', 'segurança',
    'privacidade', 'dados', 'sistema', 'aplicativo', 'app', 'dispositivo',
  };

  // Radicais produtivos de verbos regulares (-ar, -er, -ir) e substantivos/adjetivos
  static final Set<String> _arStems = {
    'estud',
    'fal',
    'preg',
    'ensin',
    'visit',
    'or',
    'cant',
    'ajud',
    'am',
    'cri',
    'trabalh',
    'entr',
    'volt',
    'fic',
    'mostr',
    'tent',
    'começ',
    'termin',
    'pens',
    'lembr',
    'pergunt',
    'compartilh',
    'organiz',
    'prepar',
    'marc',
    'salv',
    'edit',
    'guard',
    'busc',
    'procur',
    'encontr',
    'lev',
    'traz',
    'deix',
    'us',
    'aplic',
    'alter',
    'mud',
    'aument',
    'melhor',
    'cuid',
    'ampar',
    'consol',
    'apoi',
    'acompanh',
    'observ',
    'anot',
    'grav',
    'copi',
    'col',
    'recort',
    'moviment',
    'dimension',
    'format',
    'alinh',
    'ajust',
    'ativ',
    'desativ',
    'conect',
    'sincroniz',
    'export',
    'import',
    'filtr',
    'orden',
    'selecion',
    'fech',
    'complet',
    'continu',
    'par',
    'retorn',
    'ach',
    'verific',
    'confirm',
    'confi',
    'esper',
    'louv',
    'agradec',
    'ador',
    'batiz',
    'dedic',
    'edific',
    'fortalec',
    'ilumin',
    'explic',
    'cit',
    'mencion',
    'registr',
    'envi',
    'cham',
    'convid',
    'particip',
    'realiz',
    'transform',
    'compar',
    'revis',
    'test',
    'consider',
    'medit',
    'precis',
    'gost',
    'desej',
    'pass',
    'cont',
    'convers',
    'caminh',
    'tom',
  };

  static final Set<String> _erIrStems = {
    'escrev',
    'entend',
    'aprend',
    'respond',
    'receb',
    'conhec',
    'viv',
    'escolh',
    'compreend',
    'descrev',
    'resolv',
    'mant',
    'corrig',
    'proteg',
    'divid',
    'reun',
    'cumpr',
    'serv',
    'segu',
    'ouv',
    'abr',
    'assist',
    'decid',
    'defin',
    'descobr',
    'exist',
    'garant',
    'inclu',
    'permit',
    'prefer',
    'produz',
    'reduz',
    'repet',
    'sent',
    'suger',
  };

  static const List<String> _arEndings = [
    'ar',
    'o',
    'a',
    'am',
    'as',
    'amos',
    'em',
    'e',
    'es',
    'emos',
    'ava',
    'avam',
    'ava',
    'ou',
    'ei',
    'aram',
    'ará',
    'arão',
    'aria',
    'ariam',
    'ando',
    'ado',
    'ada',
    'ados',
    'adas',
    'asse',
    'assem',
    'ares',
    'armos',
  ];

  static const List<String> _erIrEndings = [
    'er',
    'ir',
    'o',
    'e',
    'em',
    'es',
    'emos',
    'imos',
    'ia',
    'iam',
    'eu',
    'iu',
    'i',
    'eram',
    'iram',
    'erá',
    'irá',
    'erão',
    'irão',
    'endo',
    'indo',
    'ido',
    'ida',
    'idos',
    'idas',
    'esse',
    'isse',
    'essem',
    'issem',
  ];

  static final RegExp _wordRegex = RegExp(
    r"[A-Za-zÀ-ÖØ-öø-ÿĀ-ž]+(?:['’-][A-Za-zÀ-ÖØ-öø-ÿĀ-ž]+)*",
  );
  static final RegExp _urlOrEmailRegex = RegExp(
    r'(?:https?://|app://|www\.|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})\S*',
    caseSensitive: false,
  );
  static final RegExp _hashtagRegex = RegExp(r'#[A-Za-z0-9_-]+');
  static final RegExp _bibleRefRegex = RegExp(r'\b\d+\s*:\s*\d+\b');
  static final RegExp _ticunaCharsRegex = RegExp(
    r'[üẽĩõũɨʃ]',
    caseSensitive: false,
  );

  late final Map<String, List<String>> _accentFoldIndex =
      _buildInitialFoldIndex();

  Map<String, List<String>> _buildInitialFoldIndex() {
    final map = <String, List<String>>{};
    for (final w in _baseDictionary) {
      final folded = TagNormalizer.stripAccents(w).toLowerCase();
      map.putIfAbsent(folded, () => <String>[]).add(w);
    }
    return map;
  }

  /// Carrega uma única vez a base completa PT-BR compactada (`assets/spellcheck/pt_br_words.txt.gz`).
  /// Falhas em testes VM sem assets são não-bloqueantes (usa o léxico embutido como fallback).
  Future<void> ensureBaseLoaded({
    Future<ByteData> Function(String key)? assetLoader,
  }) {
    if (_baseLoaded && assetLoader == null) return Future.value();
    if (_baseLoadFuture != null && assetLoader == null) {
      return _baseLoadFuture!;
    }
    final future = () async {
      try {
        final loader = assetLoader ?? rootBundle.load;
        final data = await loader(assetDictPath);
        final raw = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final unzipped = const GZipDecoder().decodeBytes(raw);
        final content = utf8.decode(unzipped, allowMalformed: true);
        final lines = const LineSplitter().convert(content);

        var inExtended = false;
        var rank = 0;
        for (var i = 0; i < lines.length; i++) {
          final w = lines[i].trim().toLowerCase();
          if (w.isEmpty) continue;
          if (w == '---') {
            inExtended = true;
            continue;
          }
          _loadedWords.add(w);
          if (!inExtended) {
            rank++;
            _commonRankedWords.add(w);
            _wordFrequencyRank.putIfAbsent(w, () => rank);
            final folded = TagNormalizer.stripAccents(w).toLowerCase();
            final bucket = _accentFoldIndex.putIfAbsent(
              folded,
              () => <String>[],
            );
            if (!bucket.contains(w)) {
              bucket.add(w);
            }
          } else if (i % 15000 == 0) {
            final folded = TagNormalizer.stripAccents(w).toLowerCase();
            if (folded != w) {
              final bucket = _accentFoldIndex.putIfAbsent(
                folded,
                () => <String>[],
              );
              if (!bucket.contains(w)) {
                bucket.add(w);
              }
            }
          }
        }
        _baseLoaded = true;
        _bumpDictVersion();
      } catch (e, st) {
        AppLogger.debug(
          'Dicionário base compactado PT-BR não carregado neste contexto: $e',
          st,
        );
      }
    }();
    if (assetLoader == null) {
      _baseLoadFuture = future;
    }
    return future;
  }

  Future<void> loadCustomDictionary(AppDatabase db) async {
    _boundDb = db;
    _ensureRemoteListener();
    unawaited(ensureBaseLoaded());
    try {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(kvKeyCustomDict))).getSingleOrNull();
      if (row == null || row.value.trim().isEmpty) return;
      final decoded = jsonDecode(row.value);
      if (decoded is List) {
        for (final item in decoded) {
          final w = item.toString().trim().toLowerCase();
          if (w.isNotEmpty) _customWords.add(w);
        }
        _bumpDictVersion();
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao carregar dicionário pessoal: $e', st);
    }
  }

  Future<void> addCustomWord(String word, {AppDatabase? db}) async {
    final clean = word.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (_customWords.add(clean)) {
      _bumpDictVersion();
    }
    if (db != null) {
      _boundDb = db;
      _ensureRemoteListener();
      try {
        final list = _customWords.toList()..sort();
        final encoded = jsonEncode(list);
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: kvKeyCustomDict,
                value: encoded,
                updatedAt: drift.Value(DateTime.now().toUtc()),
              ),
            );
        await SyncedKvBridge.publishKvChange(
          db,
          key: kvKeyCustomDict,
          value: encoded,
        );
      } catch (e, st) {
        AppLogger.debug(
          'Falha ao salvar palavra no dicionário pessoal: $e',
          st,
        );
      }
    }
  }

  void addCustomWordsMemory(Iterable<String> words) {
    var added = false;
    for (final raw in words) {
      final w = raw.trim().toLowerCase();
      if (w.isNotEmpty && _customWords.add(w)) {
        added = true;
      }
    }
    if (added) _bumpDictVersion();
  }

  bool _hasExactLexiconWord(String lower) =>
      _customWords.contains(lower) ||
      _baseDictionary.contains(lower) ||
      _loadedWords.contains(lower);

  bool isKnownWord(String rawWord, {bool isSentenceStart = true}) {
    final w = rawWord.trim();
    if (w.length <= 1) return true;
    final lower = w.toLowerCase();

    // Se está no mapa explícito de erro de ortografia/acento, é considerado incorreto
    if (_explicitTypos.containsKey(lower)) return false;

    if (_hasExactLexiconWord(lower)) {
      return true;
    }

    // Siglas todas em maiúsculo (ex.: PDF, TNM, E2EE, GPS, OAUTH)
    if (w == w.toUpperCase() && w.length <= 8) return true;

    // Termos em Ticuna com diacríticos característicos
    if (_ticunaCharsRegex.hasMatch(lower)) return true;

    // Nomes próprios iniciados com maiúscula fora do início absoluto
    if (!isSentenceStart &&
        w.codeUnitAt(0) != lower.codeUnitAt(0) &&
        !_explicitTypos.containsKey(lower)) {
      return true;
    }

    // Enclíticos e compostos com hífen (ex.: bem-estar, teocrático-bíblico, fazê-lo, lembrar-se)
    if (lower.contains('-')) {
      final parts = lower.split('-').where((p) => p.isNotEmpty).toList();
      if (parts.length == 2 && _matchesEnclitic(parts[0], parts[1])) {
        return true;
      }
      if (parts.length > 1 &&
          parts.every((p) => isKnownWord(p, isSentenceStart: true))) {
        return true;
      }
    }

    // Flexões morfológicas nominais, adjetivas e verbais em PT-BR
    if (_matchesMorphology(lower)) return true;

    return false;
  }

  static const Set<String> _encliticPronouns = {
    'me',
    'te',
    'se',
    'nos',
    'vos',
    'lhe',
    'lhes',
    'o',
    'a',
    'os',
    'as',
    'lo',
    'la',
    'los',
    'las',
    'no',
    'na',
    'nas',
  };

  bool _matchesEnclitic(String verbPart, String pronoun) {
    if (!_encliticPronouns.contains(pronoun)) return false;
    if (_hasExactLexiconWord(verbPart) || _matchesMorphology(verbPart)) {
      return true;
    }
    if (pronoun == 'lo' ||
        pronoun == 'la' ||
        pronoun == 'los' ||
        pronoun == 'las') {
      // fazê-lo -> fazer, amá-la -> amar, pô-lo -> pôr
      final stripped = verbPart
          .replaceAll('á', 'a')
          .replaceAll('â', 'a')
          .replaceAll('é', 'e')
          .replaceAll('ê', 'e')
          .replaceAll('í', 'i')
          .replaceAll('ó', 'o')
          .replaceAll('ô', 'o');
      if (_hasExactLexiconWord('${stripped}r') ||
          _hasExactLexiconWord('${verbPart}r') ||
          _hasExactLexiconWord('${stripped}s') ||
          _hasExactLexiconWord('${stripped}z')) {
        return true;
      }
    }
    return false;
  }

  bool _matchesMorphology(String lower) {
    for (final end in _arEndings) {
      if (lower.length > end.length + 1 && lower.endsWith(end)) {
        final stem = lower.substring(0, lower.length - end.length);
        if (_arStems.contains(stem)) return true;
        if (stem.endsWith('c') &&
            _arStems.contains('${stem.substring(0, stem.length - 1)}ç')) {
          return true;
        }
        if (stem.endsWith('qu') &&
            _arStems.contains('${stem.substring(0, stem.length - 2)}c')) {
          return true;
        }
        if (stem.endsWith('gu') &&
            _arStems.contains('${stem.substring(0, stem.length - 2)}g')) {
          return true;
        }
        if (_hasExactLexiconWord('${stem}ar')) return true;
      }
    }
    for (final end in _erIrEndings) {
      if (lower.length > end.length + 1 && lower.endsWith(end)) {
        final stem = lower.substring(0, lower.length - end.length);
        if (_erIrStems.contains(stem)) return true;
        if (_hasExactLexiconWord('${stem}er') ||
            _hasExactLexiconWord('${stem}ir')) {
          return true;
        }
      }
    }

    // Flexões nominais/adjetivas produtivas em PT-BR
    if (lower.endsWith('ões') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}ão')) {
        return true;
      }
    }
    if (lower.endsWith('ães') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}ão')) {
        return true;
      }
    }
    if (lower.endsWith('ãos') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}ão')) {
        return true;
      }
    }
    if (lower.endsWith('ais') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}al')) {
        return true;
      }
    }
    if (lower.endsWith('éis') && lower.length > 4) {
      final stem = lower.substring(0, lower.length - 3);
      if (_hasExactLexiconWord('${stem}el') ||
          _hasExactLexiconWord('${stem}eu')) {
        return true;
      }
    }
    if (lower.endsWith('óis') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}ol')) {
        return true;
      }
    }
    if (lower.endsWith('uis') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 3)}ul')) {
        return true;
      }
    }
    if (lower.endsWith('is') && lower.length > 4) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 2)}il')) {
        return true;
      }
    }
    if (lower.endsWith('es') && lower.length > 4) {
      final stem = lower.substring(0, lower.length - 2);
      if (_hasExactLexiconWord(stem)) return true;
      if (stem.endsWith('s') && stem.length > 2) {
        final last2 = stem.substring(stem.length - 2);
        final prefix = stem.substring(0, stem.length - 2);
        const accentedEndings = {
          'as': 'ás',
          'es': 'ês',
          'is': 'ís',
          'os': 'ós',
          'us': 'ús',
        };
        final acc = accentedEndings[last2];
        if (acc != null && _hasExactLexiconWord('$prefix$acc')) return true;
        final circ = {'es': 'ês'}[last2];
        if (circ != null && _hasExactLexiconWord('$prefix$circ')) return true;
      }
    }
    if (lower.endsWith('as') && lower.length > 4) {
      final stemO = '${lower.substring(0, lower.length - 2)}o';
      if (_hasExactLexiconWord(stemO)) return true;
    }
    if (lower.endsWith('s') && lower.length > 3) {
      if (_hasExactLexiconWord(lower.substring(0, lower.length - 1))) {
        return true;
      }
    }
    if (lower.endsWith('a') && lower.length > 3) {
      if (_hasExactLexiconWord('${lower.substring(0, lower.length - 1)}o')) {
        return true;
      }
    }
    if ((lower.endsWith('ora') || lower.endsWith('oras')) && lower.length > 4) {
      final cut = lower.endsWith('s') ? lower.length - 2 : lower.length - 1;
      if (_hasExactLexiconWord(lower.substring(0, cut))) return true;
    }
    if (lower.endsWith('mente') && lower.length > 7) {
      final adj = lower.substring(0, lower.length - 5);
      if (_hasExactLexiconWord(adj) || _hasExactLexiconWord('${adj}o')) {
        return true;
      }
      final unfolded = TagNormalizer.stripAccents(adj);
      if (_accentFoldIndex[unfolded]?.any((c) => _hasExactLexiconWord(c)) ==
          true) {
        return true;
      }
    }
    for (final suf in const [
      'íssimo',
      'íssima',
      'íssimos',
      'íssimas',
      'zinho',
      'zinha',
      'zinhos',
      'zinhas',
      'inho',
      'inha',
      'inhos',
      'inhas',
    ]) {
      if (lower.endsWith(suf) && lower.length > suf.length + 2) {
        final root = lower.substring(0, lower.length - suf.length);
        if (_hasExactLexiconWord(root) ||
            _hasExactLexiconWord('${root}o') ||
            _hasExactLexiconWord('${root}a') ||
            _hasExactLexiconWord('${root}e')) {
          return true;
        }
      }
    }
    for (final pre in const ['des', 're', 'in', 'im', 'pré', 'pós', 'sub']) {
      if (lower.startsWith(pre) && lower.length > pre.length + 3) {
        final rest = lower.substring(pre.length);
        if (_hasExactLexiconWord(rest)) return true;
      }
    }

    return false;
  }

  static const String _ptAlphabet = 'aáàâãbcçdeéêfghiíjklmnoóôõpqrstuúvwxyz';

  static Iterable<String> _edit1Candidates(String word) sync* {
    final len = word.length;
    for (var i = 0; i < len; i++) {
      yield word.substring(0, i) + word.substring(i + 1);
    }
    for (var i = 0; i < len - 1; i++) {
      yield word.substring(0, i) +
          word[i + 1] +
          word[i] +
          word.substring(i + 2);
    }
    for (var i = 0; i < len; i++) {
      for (var k = 0; k < _ptAlphabet.length; k++) {
        final ch = _ptAlphabet[k];
        if (ch != word[i]) {
          yield word.substring(0, i) + ch + word.substring(i + 1);
        }
      }
    }
    for (var i = 0; i <= len; i++) {
      for (var k = 0; k < _ptAlphabet.length; k++) {
        yield word.substring(0, i) + _ptAlphabet[k] + word.substring(i);
      }
    }
  }

  static Iterable<String> _phoneticCandidates(String lower) sync* {
    const pairs = [
      ('ç', 'ss'),
      ('ss', 'ç'),
      ('ç', 'c'),
      ('c', 'ç'),
      ('s', 'z'),
      ('z', 's'),
      ('ch', 'x'),
      ('x', 'ch'),
      ('j', 'g'),
      ('g', 'j'),
      ('x', 'ss'),
      ('ss', 's'),
      ('s', 'ss'),
      ('rr', 'r'),
      ('r', 'rr'),
      ('nb', 'mb'),
      ('np', 'mp'),
      ('ex', 'es'),
      ('es', 'ex'),
      ('sc', 'ss'),
      ('qu', 'c'),
    ];
    for (final (from, to) in pairs) {
      var idx = lower.indexOf(from);
      while (idx != -1) {
        yield '${lower.substring(0, idx)}$to${lower.substring(idx + from.length)}';
        idx = lower.indexOf(from, idx + 1);
      }
    }
    if (!lower.startsWith('h') && lower.length > 2) {
      yield 'h$lower';
    }
  }

  List<String> suggest(String rawWord, {int limit = 5}) {
    final trimmed = rawWord.trim();
    if (trimmed.isEmpty) return const [];
    final lower = trimmed.toLowerCase();
    final preserveCap = trimmed[0] != lower[0];

    String matchCase(String cand) {
      if (!preserveCap || cand.isEmpty) return cand;
      if (cand[0] != cand[0].toLowerCase()) return cand;
      return cand[0].toUpperCase() + cand.substring(1);
    }

    final cached = _suggestCache[lower];
    if (cached != null) {
      return cached.take(limit).map(matchCase).toList();
    }

    final suggestions = <String>[];
    void addUnique(String candidate) {
      if (!suggestions.contains(candidate)) {
        suggestions.add(candidate);
      }
    }

    final explicit = _explicitTypos[lower];
    if (explicit != null) {
      for (final s in explicit) {
        addUnique(s);
      }
    }

    final folded = TagNormalizer.stripAccents(lower);
    final accentMatches = _accentFoldIndex[folded];
    if (accentMatches != null) {
      final sortedAccents = List<String>.from(accentMatches)
        ..sort((a, b) {
          final ra = _wordFrequencyRank[a] ?? 999999;
          final rb = _wordFrequencyRank[b] ?? 999999;
          return ra != rb ? ra.compareTo(rb) : a.compareTo(b);
        });
      for (final m in sortedAccents) {
        addUnique(m);
      }
    }

    // Probes rápidos edit-1 + variações fonéticas PT-BR
    if (suggestions.length < limit) {
      final fastHits = <({String word, int rank})>[];
      final seenFast = <String>{...suggestions};
      void checkCand(String cand) {
        if (cand.length <= 1 || seenFast.contains(cand)) return;
        if (_hasExactLexiconWord(cand)) {
          seenFast.add(cand);
          fastHits.add((
            word: cand,
            rank:
                _wordFrequencyRank[cand] ??
                (_baseDictionary.contains(cand) ? 2000 : 120000),
          ));
          return;
        }
        final fold = TagNormalizer.stripAccents(cand);
        final acc = _accentFoldIndex[fold];
        if (acc != null) {
          for (final match in acc) {
            if (!seenFast.contains(match)) {
              seenFast.add(match);
              fastHits.add((
                word: match,
                rank: _wordFrequencyRank[match] ?? 10000,
              ));
            }
          }
        }
      }

      for (final p in _phoneticCandidates(lower)) {
        checkCand(p);
      }
      if (lower.length <= 18) {
        for (final e1 in _edit1Candidates(lower)) {
          checkCand(e1);
        }
      }
      fastHits.sort((a, b) {
        final r = a.rank.compareTo(b.rank);
        return r != 0 ? r : a.word.compareTo(b.word);
      });
      for (final item in fastHits) {
        addUnique(item.word);
        if (suggestions.length >= limit) break;
      }
    }

    // Scan limitado apenas ao vocabulário frequente (evita travar em 335k)
    if (suggestions.length < limit) {
      final scored = <({String word, int dist, int rank})>[];
      final maxDist = lower.length <= 4 ? 1 : 2;
      final scanSource = _commonRankedWords.isNotEmpty
          ? _commonRankedWords.take(15000)
          : _baseDictionary;
      final seenScored = <String>{...suggestions};

      void testPool(Iterable<String> pool) {
        for (final candidate in pool) {
          if (seenScored.contains(candidate)) continue;
          if ((candidate.length - lower.length).abs() > maxDist) continue;
          final dist = _damerauLevenshtein(lower, candidate);
          if (dist <= maxDist && dist > 0) {
            seenScored.add(candidate);
            scored.add((
              word: candidate,
              dist: dist,
              rank: _wordFrequencyRank[candidate] ?? 50000,
            ));
          }
        }
      }

      testPool(_baseDictionary);
      if (scored.length < limit && _commonRankedWords.isNotEmpty) {
        testPool(scanSource);
      }
      for (final typoEntry in _explicitTypos.entries) {
        if ((typoEntry.key.length - lower.length).abs() <= 1) {
          final dist = _damerauLevenshtein(lower, typoEntry.key);
          if (dist <= 1) {
            for (final target in typoEntry.value) {
              if (!seenScored.contains(target)) {
                seenScored.add(target);
                scored.add((word: target, dist: dist, rank: 100));
              }
            }
          }
        }
      }
      scored.sort((a, b) {
        final d = a.dist.compareTo(b.dist);
        if (d != 0) return d;
        final r = a.rank.compareTo(b.rank);
        return r != 0 ? r : a.word.compareTo(b.word);
      });
      for (final item in scored) {
        addUnique(item.word);
        if (suggestions.length >= limit) break;
      }
    }

    if (_suggestCache.length >= 2000) {
      _suggestCache.clear();
    }
    _suggestCache[lower] = List<String>.unmodifiable(suggestions);
    return suggestions.take(limit).map(matchCase).toList();
  }

  List<SpellcheckIssue> findMisspellings(
    String text, {
    List<({int start, int end})> ignoredRanges = const [],
  }) {
    if (text.trim().isEmpty) return const [];

    final skipRanges = <({int start, int end})>[...ignoredRanges];
    for (final m in _urlOrEmailRegex.allMatches(text)) {
      skipRanges.add((start: m.start, end: m.end));
    }
    for (final m in _hashtagRegex.allMatches(text)) {
      skipRanges.add((start: m.start, end: m.end));
    }
    for (final m in _bibleRefRegex.allMatches(text)) {
      skipRanges.add((start: m.start, end: m.end));
    }

    bool inIgnored(int s, int e) {
      for (final r in skipRanges) {
        if (s < r.end && e > r.start) return true;
      }
      return false;
    }

    bool isStartOfSentence(int wordStart) {
      var i = wordStart - 1;
      while (i >= 0 && (text[i] == ' ' || text[i] == '\t')) {
        i--;
      }
      if (i < 0) return true;
      final prev = text[i];
      return prev == '\n' || prev == '.' || prev == '!' || prev == '?';
    }

    final issues = <SpellcheckIssue>[];
    for (final m in _wordRegex.allMatches(text)) {
      if (inIgnored(m.start, m.end)) continue;
      final word = m.group(0)!;
      if (word.length <= 1) continue;
      final atStart = isStartOfSentence(m.start);
      if (!isKnownWord(word, isSentenceStart: atStart)) {
        issues.add(
          SpellcheckIssue(
            start: m.start,
            end: m.end,
            word: word,
            suggestions: suggest(word),
          ),
        );
      }
    }
    return issues;
  }

  static int _damerauLevenshtein(String a, String b) {
    final la = a.length;
    final lb = b.length;
    if (la == 0) return lb;
    if (lb == 0) return la;

    final d = List.generate(la + 1, (_) => List<int>.filled(lb + 1, 0));
    for (var i = 0; i <= la; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= lb; j++) {
      d[0][j] = j;
    }

    for (var i = 1; i <= la; i++) {
      for (var j = 1; j <= lb; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var val = math.min(
          d[i - 1][j] + 1,
          math.min(d[i][j - 1] + 1, d[i - 1][j - 1] + cost),
        );
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          val = math.min(val, d[i - 2][j - 2] + 1);
        }
        d[i][j] = val;
      }
    }
    return d[la][lb];
  }
}
