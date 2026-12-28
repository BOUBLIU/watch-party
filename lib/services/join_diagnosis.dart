import 'dart:async';
import 'dart:io';

import 'tailscale.dart';

/// Pourquoi l'invité·e n'arrive pas à rejoindre le salon.
enum JoinProblem {
  /// Le Tailscale de cet appareil n'est pas connecté.
  myTailscale,

  /// Cet appareil ne trouve aucun chemin vers le PC de l'hôte (Tailscale
  /// fermé ici, le plus souvent).
  noRoute,

  /// Le PC de l'hôte n'est pas en ligne sur Tailscale (éteint, en veille…).
  hostOffline,

  /// Le PC de l'hôte répond, mais pas le salon : Choupiflix y est fermé, ou
  /// le port a changé.
  noRoom,

  /// Le PC de l'hôte refuse cet appareil : il ne passe pas par Tailscale.
  wrongNetwork,

  /// Rien de sûr.
  unknown,
}

/// La cause d'une tentative ratée, le message à afficher et la ligne du journal.
class JoinDiagnosis {
  const JoinDiagnosis(this.problem, {required this.cause, this.report});

  final JoinProblem problem;

  /// L'erreur de connexion, en quelques mots (pour le journal).
  final String cause;

  /// Ce que disait Tailscale sur cet appareil (PC seulement).
  final TailscaleReport? report;

  // Codes d'erreur du système : Linux / Android, Windows, macOS.
  static const _refused = {111, 10061, 61};
  static const _unreachable = {101, 113, 10051, 10065, 51, 65};

  static int? _code(Object error) => error is SocketException ? error.osError?.errorCode : null;

  /// La connexion a été refusée : l'appareil répond, mais rien n'écoute sur ce port.
  static bool refused(Object error) => _refused.contains(_code(error));

  /// Le salon a refusé le code (HTTP 403) : seul cas où il faut une nouvelle
  /// invitation. Toute autre réponse ou coupure se réessaie.
  static bool badCode(Object error) => error is WebSocketException && error.httpStatusCode == 403;

  /// Le PC de l'hôte a répondu (refus de connexion, ou réponse HTTP qui n'est
  /// pas le salon) : inutile de demander à Tailscale s'il est en ligne.
  /// Le salon refuse cet appareil parce qu'il ne passe pas par Tailscale.
  static bool wrongNetwork(Object error) => error is WebSocketException && error.httpStatusCode == refusedNetworkStatus;

  /// Réponse du salon à un appareil hors Tailscale : la même que
  /// `NetworkPolicy.refusedStatus` (services/ ne dépend pas de sync/ ; un test
  /// vérifie que les deux restent égales).
  static const refusedNetworkStatus = 421;

  static bool hostAnswered(Object error) =>
      refused(error) || error is WebSocketException && error.httpStatusCode != null;

  static JoinDiagnosis of(Object error, TailscaleReport? report, String host) {
    final code = _code(error);
    final cause = switch (error) {
      TimeoutException() => 'pas de réponse',
      SocketException() when _refused.contains(code) => 'connexion refusée',
      SocketException() when _unreachable.contains(code) => 'aucun chemin',
      SocketException() => 'erreur réseau${code == null ? '' : ' $code'}',
      // Jamais le texte de l'erreur : il contient l'adresse complète, donc le code du salon.
      WebSocketException(:final httpStatusCode?) => 'réponse HTTP $httpStatusCode',
      WebSocketException() => 'échange coupé',
      _ => '${error.runtimeType}',
    };
    JoinDiagnosis d(JoinProblem p) => JoinDiagnosis(p, cause: cause, report: report);
    if (wrongNetwork(error)) return d(JoinProblem.wrongNetwork);
    if (hostAnswered(error)) return d(JoinProblem.noRoom);
    if (report != null) {
      if (report.state != TailscaleState.connected || report.selfOnline == false) return d(JoinProblem.myTailscale);
      final online = report.online(host);
      if (online == false) return d(JoinProblem.hostOffline);
      if (online == true) return d(JoinProblem.noRoom);
    }
    if (_unreachable.contains(code)) return d(JoinProblem.noRoute);
    return d(JoinProblem.unknown);
  }

  /// Le message affiché. [autoTailscale] : l'app relance Tailscale toute seule.
  String message(int port, {required bool autoTailscale}) => switch (problem) {
    JoinProblem.myTailscale => switch (report?.state) {
      TailscaleState.needsLogin =>
        'Ton Tailscale demande de te reconnecter à ton compte : ouvre Tailscale (près de l\'horloge).',
      _ when autoTailscale => 'Ton Tailscale n\'est pas connecté : Choupiflix le relance et réessaie tout seul.',
      _ => 'Ton Tailscale n\'est pas connecté : ouvre Tailscale (près de l\'horloge) et attends qu\'il soit connecté.',
    },
    JoinProblem.noRoute =>
      'Cet appareil ne trouve pas le PC de l\'hôte : vérifie que Tailscale y est ouvert et connecté.',
    JoinProblem.hostOffline =>
      'Le PC de l\'hôte n\'est pas connecté à Tailscale : il est éteint, en veille, ou Tailscale y est fermé.',
    JoinProblem.noRoom =>
      'Le PC de l\'hôte répond, mais pas le salon sur le port $port : Choupiflix y est fermé, ou le port a '
          'changé (dans ce cas, demande une nouvelle invitation).',
    JoinProblem.wrongNetwork =>
      'Le PC de l\'hôte refuse cet appareil : la connexion ne passe pas par Tailscale. Ouvre Tailscale ici, '
          'puis recolle une invitation copiée sur le PC de l\'hôte.',
    JoinProblem.unknown =>
      'Le PC de l\'hôte ne répond pas. Vérifie qu\'il est allumé, avec Choupiflix et Tailscale ouverts.',
  };

  /// Pour le journal : où l'on a essayé, et ce qu'on sait.
  String detail(String host, int port) {
    final r = report;
    final parts = ['$host:$port', cause];
    if (r != null) {
      parts.add(r.selfOnline == false ? '${r.state.label}, hors contact' : r.state.label);
      final online = r.online(host);
      if (online != null) parts.add('PC de l\'hôte ${online ? 'en ligne' : 'hors ligne'} sur Tailscale');
    }
    return parts.join(', ');
  }
}
