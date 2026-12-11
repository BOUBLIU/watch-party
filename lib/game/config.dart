/// Toutes les valeurs chiffrées du jeu (points, durées, cotes, limites).
/// Un seul endroit à modifier pour équilibrer.
abstract final class GameConfig {
  /// Le jeu se joue à deux : un appareil en plus (tablette…) reprend l'un des
  /// deux profils au lieu d'en créer un troisième.
  static const players = 2;

  // ------------------------------------------------------------- Points
  static const startingBalance = 100;
  static const episodeTogetherReward = 10;
  static const ratingReward = 5;

  // -------------------------------------------------------------- Notes
  static const ratingMax = 5;
  static const commentMaxLength = 200;

  /// Écart de note qui affiche « Gros désaccord ».
  static const bigDisagreement = 3;

  /// Proportion lue pour considérer un épisode comme terminé.
  static const episodeEndFraction = 0.9;

  // -------------------------------------------------------------- Paris
  /// Paris que chacun peut écrire à la fin d'un épisode (sur le suivant).
  static const betsPerPersonPerEpisode = 3;
  static const betMinLength = 5;
  static const betMaxLength = 140;

  /// Probabilités au choix de l'auteur du pari (elles fixent les cotes).
  static const betLikelihoods = [
    (0.15, 'Peu probable'),
    (0.35, 'Possible'),
    (0.5, 'Une chance sur deux'),
    (0.65, 'Probable'),
    (0.85, 'Très probable'),
  ];
  static const minStake = 5;
  static const maxStake = 50;
  static const minOdds = 1.1;
  static const maxOdds = 10.0;

  /// Nombre de vidéos lancées gardées en mémoire (paris trop tardifs).
  static const launchedMemory = 500;

  /// Un gain d'au moins ce montant devient un souvenir « gros pari gagné ».
  static const bigWinMemory = 100;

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

  /// Nombre d'épisodes et de films montrés dans la frise.
  static const timelineSize = 300;

  /// Intervalle de comptage du temps passé ensemble.
  static const togetherTick = Duration(seconds: 15);

  /// Une séance : lecture ensemble, coupée par une pause de plus de 30 min.
  static const sessionGap = Duration(minutes: 30);

  /// Une soirée : séances espacées de moins de 2 h (record de binge).
  static const eveningGap = Duration(hours: 2);

  /// Compatibilité : épisodes notés avec au plus 1 point d'écart.
  static const compatibleGap = 1;

  /// Série qui s'est effondrée : au moins 6 épisodes notés, 3 premiers contre 3 derniers.
  static const collapseMinEpisodes = 6;
  static const collapseWindow = 3;

  /// Série la plus imprévisible : au moins 5 paris tranchés.
  static const unpredictableMinBets = 5;

  // ----------------------------------------------------------- Swipe
  /// Cartes envoyées à un appareil à chaque demande.
  static const swipeDeckSize = 50;

  /// Le paquet commun est reconstruit au plus souvent toutes les 12 h,
  /// ou plus tôt quand il ne reste presque plus de cartes à voter.
  static const swipePoolTtl = Duration(hours: 12);
  static const swipePoolLow = 15;

  /// Un titre refusé ne revient pas avant 60 jours.
  static const swipeRefuseDays = 60;

  /// Titres likés par l'autre : glissés environ 1 carte sur 3 dans les 10 premières.
  static const swipePendingWindow = 10;
  static const swipePendingEvery = 3;

  /// Recommandations TMDB : à partir des 5 derniers titres vus ensemble, 8 chacun.
  static const swipeRecoSeeds = 5;
  static const swipeRecosPerSeed = 8;
}
