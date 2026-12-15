import 'download.dart';

/// A chat model you can choose for Talk it through: one .litertlm file,
/// pinned to a commit on Hugging Face and checked by its SHA-256.
///
/// Picked by tool/ai/chat/eval.py (a made-up diary, the same talks for
/// each): see tool/ai/chat/README.md for what each one did.
class TalkModel {
  const TalkModel({
    required this.id,
    required this.name,
    required this.maker,
    required this.file,
    required this.line,
    required this.points,
    required this.goodRam,
    required this.minRam,
    this.warning,
    this.recommended = false,
    this.mtp = false,
  });

  /// Also its folder on the phone: a new file is a new id.
  final String id;
  final String name;
  final String maker;
  final ModelFile file;

  /// A few words on what it's like.
  final String line;

  /// What stands out, good or not: two or three short points.
  final List<String> points;

  /// Memory (as the phone reports it, in GB) to run it well, and at all.
  final double goodRam;
  final double minRam;

  /// What to know before choosing it.
  final String? warning;
  final bool recommended;

  /// It carries a drafter for speculative decoding (Gemma 4 does): used on
  /// the graphics chip, where it writes quicker.
  final bool mtp;

  int get bytes => file.bytes;

  /// Room it needs: the file, LiteRT-LM's prepared copy of the weights
  /// (about a third more) and some to spare.
  int get needs => (bytes * 1.35).round() + 400000000;
}

const talkModels = [
  TalkModel(
    id: 'gemma-4-e2b-1',
    name: 'Gemma 4 E2B',
    maker: 'Google · Apache 2.0',
    file: ModelFile(
      'model.litertlm',
      'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/ee5aff3ceb300961612fa38b314dd4ff8dfabea0/gemma-4-E2B-it.litertlm',
      2481831936,
      '3bbd6af6e175fec302cf1a0ebbbf13a0dd15a446215e20abec980042d9f27415',
    ),
    line: 'Warm, honest, sticks to your diary',
    points: ['Says so when it doesn’t know', 'Quick on most phones'],
    goodRam: 6.5,
    minRam: 5,
    recommended: true,
    mtp: true,
  ),
  TalkModel(
    id: 'gemma-4-e4b-1',
    name: 'Gemma 4 E4B',
    maker: 'Google · Apache 2.0',
    file: ModelFile(
      'model.litertlm',
      'https://huggingface.co/litert-community/gemma-4-E4B-it-litert-lm/resolve/80a37bb066c198b9464c839124b8541c33d5463f/gemma-4-E4B-it.litertlm',
      3486040064,
      '5fe10535721076d52470ace26f54952b1648fbbaf5e56f707e5432a74dc5bd1d',
    ),
    line: 'The most like a friend',
    points: ['Thoughtful, natural replies', 'Needs a big phone; slower'],
    goodRam: 10.5,
    minRam: 7,
    mtp: true,
  ),
  TalkModel(
    id: 'lfm-2.5-1.2b-1',
    name: 'LFM 2.5 1.2B',
    maker: 'Liquid AI · LFM Open License',
    file: ModelFile(
      'model.litertlm',
      'https://huggingface.co/litert-community/LFM2.5-1.2B-Instruct/resolve/9d37139c974f98730f275e9e35a5a9c3674c8702/LFM2.5-1.2B-Instruct_int4.litertlm',
      736015744,
      'e904729a8a8a0160658cb7cd22992e270a0547c05cc45b08c47ece5c0e29425b',
    ),
    line: 'Small and quick, for smaller phones',
    points: ['Fast, light on memory'],
    warning: 'It can mix up your days and make things up. Check what it says.',
    goodRam: 3.5,
    minRam: 2.5,
  ),
];

TalkModel? talkModel(String? id) {
  for (final m in talkModels) {
    if (m.id == id) return m;
  }
  return null;
}

/// What this phone has, from the native side.
class Device {
  const Device({required this.ram, required this.free, this.arm64 = true, this.country, this.name = ''});

  /// Total memory and free room, in bytes.
  final int ram;
  final int free;
  final bool arm64;

  /// From the SIM or network, upper case ("AE"), for helplines.
  final String? country;
  final String name;

  double get ramGb => ram / 1e9;

  /// The memory as sold: Android reports less than the box says (an 8 GB
  /// Galaxy A55 reports about 7.4 GB), so this rounds up to the usual sizes.
  int get ramSold {
    final gib = ram / (1 << 30);
    return const [1, 2, 3, 4, 6, 8, 12, 16, 24, 32].firstWhere((s) => s >= gib, orElse: () => gib.ceil());
  }

  factory Device.fromMap(Map m) => Device(
    ram: (m['ram'] as num?)?.toInt() ?? 0,
    free: (m['free'] as num?)?.toInt() ?? 0,
    arm64: m['arm64'] != false,
    country: m['country'] as String?,
    name: (m['phone'] as String?) ?? '',
  );
}

enum Fit {
  good('Runs well'),
  slow('Runs, slower'),
  room('Needs more free space'),
  no('Too big for this phone');

  const Fit(this.label);

  final String label;
}

/// Whether [d] can run [m]: memory first, then room for it (unless it's
/// already here).
Fit fitOf(TalkModel m, Device d, {bool here = false}) {
  if (!d.arm64 || d.ramGb < m.minRam) return Fit.no;
  if (!here && d.free < m.needs) return Fit.room;
  return d.ramGb >= m.goodRam ? Fit.good : Fit.slow;
}

/// "2.5 GB", "736 MB".
String sizeLabel(int bytes) => bytes >= 1e9 ? '${(bytes / 1e9).toStringAsFixed(1)} GB' : '${(bytes / 1e6).round()} MB';
