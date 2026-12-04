import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart' as drift show Value;

import '../../database/app_database.dart';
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
/// - Reconhecimento morfológico de flexões nominais (`-s`, `-es`, `-ões`, `-mente`, `-ção`) e
///   verbais regulares (`-ar`, `-er`, `-ir`) a partir de radicais PT-BR curados.
/// - Correção automática de acentuação comum (`voce` -> `você`, `biblia` -> `bíblia`, etc.)
///   e distância de edição Damerau-Levenshtein <= 2.
/// - Ignora URLs, hashtags `#...`, referências bíblicas (`83:18`), siglas maiúsculas,
///   ortografia Ticuna (`ü`, palavras cadastradas) e nomes próprios iniciados em maiúscula no texto.
class PtBrSpellcheckService {
  PtBrSpellcheckService._();

  static final PtBrSpellcheckService instance = PtBrSpellcheckService._();

  static const String kvKeyCustomDict = 'spellcheck_custom_dict_v1';

  final Set<String> _customWords = <String>{};
  int _dictVersion = 0;

  int get dictVersion => _dictVersion;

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

  late final Map<String, List<String>> _accentFoldIndex = _buildFoldIndex();

  Map<String, List<String>> _buildFoldIndex() {
    final map = <String, List<String>>{};
    for (final w in _baseDictionary) {
      final folded = TagNormalizer.stripAccents(w).toLowerCase();
      map.putIfAbsent(folded, () => <String>[]).add(w);
    }
    return map;
  }

  Future<void> loadCustomDictionary(AppDatabase db) async {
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
        _dictVersion++;
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao carregar dicionário pessoal: $e', st);
    }
  }

  Future<void> addCustomWord(String word, {AppDatabase? db}) async {
    final clean = word.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (_customWords.add(clean)) {
      _dictVersion++;
    }
    if (db != null) {
      try {
        final list = _customWords.toList()..sort();
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: kvKeyCustomDict,
                value: jsonEncode(list),
                updatedAt: drift.Value(DateTime.now().toUtc()),
              ),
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
    if (added) _dictVersion++;
  }

  bool isKnownWord(String rawWord, {bool isSentenceStart = true}) {
    final w = rawWord.trim();
    if (w.length <= 1) return true;
    final lower = w.toLowerCase();

    // Se está no mapa explícito de erro de ortografia/acento, é considerado incorreto
    if (_explicitTypos.containsKey(lower)) return false;

    if (_customWords.contains(lower) || _baseDictionary.contains(lower)) {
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

    // Compostos com hífen (ex.: bem-estar, teocrático-bíblico)
    if (lower.contains('-')) {
      final parts = lower.split('-').where((p) => p.isNotEmpty).toList();
      if (parts.length > 1 &&
          parts.every((p) => isKnownWord(p, isSentenceStart: true))) {
        return true;
      }
    }

    // Flexões morfológicas regulares em PT-BR
    if (_matchesMorphology(lower)) return true;

    return false;
  }

  bool _matchesMorphology(String lower) {
    for (final end in _arEndings) {
      if (lower.length > end.length + 1 && lower.endsWith(end)) {
        final stem = lower.substring(0, lower.length - end.length);
        if (_arStems.contains(stem)) return true;
        // c -> ç / g -> gu / qu alternância ortográfica simples
        if (stem.endsWith('c') &&
            _arStems.contains('${stem.substring(0, stem.length - 1)}ç')) {
          return true;
        }
      }
    }
    for (final end in _erIrEndings) {
      if (lower.length > end.length + 1 && lower.endsWith(end)) {
        final stem = lower.substring(0, lower.length - end.length);
        if (_erIrStems.contains(stem)) return true;
      }
    }

    // Plural simples e adverbial
    if (lower.endsWith('s') && lower.length > 3) {
      final singular = lower.substring(0, lower.length - 1);
      if (_baseDictionary.contains(singular) ||
          _customWords.contains(singular)) {
        return true;
      }
    }
    if (lower.endsWith('es') && lower.length > 4) {
      final stem = lower.substring(0, lower.length - 2);
      if (_baseDictionary.contains(stem)) return true;
    }
    if (lower.endsWith('mente') && lower.length > 7) {
      var adj = lower.substring(0, lower.length - 5);
      if (_baseDictionary.contains(adj) ||
          _baseDictionary.contains('${adj}o')) {
        return true;
      }
    }
    if (lower.endsWith('ções') && lower.length > 5) {
      final sing = '${lower.substring(0, lower.length - 4)}ção';
      if (_baseDictionary.contains(sing)) return true;
    }

    return false;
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

    final suggestions = <String>[];
    void addUnique(String candidate) {
      final formatted = matchCase(candidate);
      if (!suggestions.contains(formatted)) {
        suggestions.add(formatted);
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
      for (final m in accentMatches) {
        addUnique(m);
      }
    }

    if (suggestions.length >= limit) {
      return suggestions.take(limit).toList();
    }

    final scored = <({String word, int dist})>[];
    final maxDist = lower.length <= 4 ? 1 : 2;
    for (final candidate in _baseDictionary) {
      if ((candidate.length - lower.length).abs() > maxDist) continue;
      final dist = _damerauLevenshtein(lower, candidate);
      if (dist <= maxDist && dist > 0) {
        scored.add((word: candidate, dist: dist));
      }
    }
    for (final typoEntry in _explicitTypos.entries) {
      if ((typoEntry.key.length - lower.length).abs() <= maxDist) {
        final dist = _damerauLevenshtein(lower, typoEntry.key);
        if (dist <= 1) {
          for (final target in typoEntry.value) {
            scored.add((word: target, dist: dist));
          }
        }
      }
    }
    scored.sort((a, b) {
      final d = a.dist.compareTo(b.dist);
      return d != 0 ? d : a.word.compareTo(b.word);
    });
    for (final item in scored) {
      addUnique(item.word);
      if (suggestions.length >= limit) break;
    }

    return suggestions.take(limit).toList();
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
