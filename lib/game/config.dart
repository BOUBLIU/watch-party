/// Toutes les valeurs chiffrées du jeu (points, durées, cotes, limites).
/// Un seul endroit à modifier pour équilibrer.
abstract final class GameConfig {
  // ------------------------------------------------------------- Points
  static const startingBalance = 100;
  static const episodeTogetherReward = 10;
  static const ratingReward = 5;

  // -------------------------------------------------------------- Notes
  static const ratingMax = 5;
  static const commentMaxLength = 200;

  /// Écart de note qui affiche « Gros désaccord ».
  static const bigDisagreement = 3;

  /// Après ce délai sans la seconde note, les paris sont générés quand même.
  static const secondRatingTimeout = Duration(minutes: 10);

  /// Proportion lue pour considérer un épisode comme terminé.
  static const episodeEndFraction = 0.9;

  // -------------------------------------------------------------- Paris
  static const betsPerEpisode = 4;
  static const minStake = 5;
  static const maxStake = 50;
  static const minProbability = 0.05;
  static const maxProbability = 0.95;
  static const minOdds = 1.1;
  static const maxOdds = 10.0;
  static const spoilerReplacementsPerEpisode = 2;

  /// Un gain d'au moins ce montant devient un souvenir « gros pari gagné ».
  static const bigWinMemory = 100;

  /// Modèle Claude par défaut (modifiable dans les réglages de l'hôte).
  static const defaultClaudeModel = 'claude-haiku-5-5';
  static const claudeModels = ['claude-haiku-5-5', 'claude-sonnet-5-5', 'claude-opus-5-5'];
  static const claudeMaxTokens = 4000;
  static const claudeTimeout = Duration(seconds: 90);

  /// Un essai, plus un nouvel essai si la réponse n'est pas du JSON valide.
  static const claudeAttempts = 2;

  // ----------------------------------------------------------- Boutique
  static const minOfferPrice = 10;
  static const maxOfferPrice = 500;
  static const jokerPrice = 100;
  static const voucherReminderInterval = Duration(days: 1);
  static const voucherLateAfter = Duration(days: 7);
  static const defaultOffers = [
    ('Un massage', 'Vingt minutes, huile comprise.', 80),
    ('Choisir la prochaine série', 'Sans discussion possible.', 40),
    ('Petit-déj au lit', 'Café, croissants et jus pressé.', 120),
  ];

  // -------------------------------------------------------------- Pacte
  static const betrayalPenalty = 30;

  // ------------------------------------------------ Stats et souvenirs
  /// Paliers d'heures ensemble : 10 h, 50 h, 100 h, puis toutes les 100 h.
  static const hourMilestones = [10, 50, 100];
  static const hourMilestoneStep = 100;

  /// Deux « moments préférés » à moins de cet écart forment un moment partagé.
  static const sharedMomentWindow = Duration(seconds: 30);

  /// Intervalle de comptage du temps passé ensemble.
  static const togetherTick = Duration(seconds: 15);
}
