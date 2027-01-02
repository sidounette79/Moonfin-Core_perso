/// One entry in the hand-maintained OTA changelog shown in
/// Réglages > À propos > Patch OTA.
///
/// 27.10, Sid ("il faudrait un endroit ou je vois de quelle OTA il s'agit
/// avec un truc clair pour toi comme pour moi. Date et heure + modif
/// principale peut etre ?"): update this list every time a patch is pushed
/// to carba-tv-changes, newest entry first, so both of us can tell which
/// fix actually landed on a given install without guessing from a bare
/// patch number.
///
/// 28.10, Sid ("si on pouvait avoir l'heure en plus de la date et le
/// numéro du patch ça serait top") - date ALWAYS includes the time now
/// (`dd.mm HHhMM`), and patchNumber gets filled in once the commit's own
/// patch actually publishes (check the GitHub Actions run's "Published
/// Patch" log line - several commits pushed back to back never publish
/// their own patch, only the last one of a batch does, so those share that
/// batch's number once it lands).
class OtaChangelogEntry {
  final String date;
  final String title;

  /// 28.10, Sid ("si on pouvait avoir l'heure en plus de la date et le
  /// numéro du patch ça serait top") - null when the entry's own patch
  /// hasn't actually published yet (pushing another commit before a patch
  /// publishes cancels it - several of 28.10's commits never shipped their
  /// own patch, only the last one of a batch does, bundling everything
  /// since the previous published patch).
  ///
  /// This is the MOBILE flavor's number - build-android.sh always publishes
  /// mobile before androidTv in the same run, so TV's own number for the
  /// same patch is consistently this minus 1 (confirmed 28.10 22h: mobile
  /// 13 / TV 12). Not worth a second field for a number this derivable.
  final int? patchNumber;

  const OtaChangelogEntry({
    required this.date,
    required this.title,
    this.patchNumber,
  });
}

/// Everything here is on top of the release tagged "2.6.3" (27.10 07h52 -
/// needed one reinstall, the current OTA base). 28.10: that tag name was
/// actually wrong - pubspec.yaml at that commit still said `version:
/// 2.6.2`, confirmed by the built APK's own manifest (`carba24.apk`,
/// byte-identical to the server build). The real version is 2.6.2, not
/// 2.6.3 - keep that in mind if comparing against an installed app's
/// displayed version.
///
/// 28.10, tag "2.6.4": a real release, not a patch - restart_app ships
/// native Android code, which Shorebird's Dart-only patches can't add to
/// an already-installed APK. Needs the one-time reinstall like 2.6.3 did;
/// this becomes the new OTA base going forward. Verified this tag name
/// actually matches `version:` in pubspec.yaml before pushing it, unlike
/// last time.
///
/// 03.11, tag "2.6.11": another real release - the CROP zoom-mode cap
/// below is native Kotlin (Media3VideoView.kt/LetterboxCropLayout.kt);
/// confirmed Shorebird itself refused to publish it as a patch ("Breaking
/// differences" in the native bytecode, exit code 70) before tagging.
/// 19.11, Sid : « est-ce que tu pourrais aussi remettre, dans la liste des
/// patchs OTA, ce que chaque patch contient dans les grandes lignes ? On a
/// eu un moment et ça s'est arrêté et pourtant c'était bien pratique. »
/// Exact : plus rien n'avait été ajouté ici depuis le 03.11, alors que
/// quinze jours de correctifs ont été publiés entre-temps. Les entrées
/// ci-dessous rattrapent ce retard, reconstituées depuis l'historique git
/// et les numéros de patch réellement publiés par les runs GitHub.
/// 24.11, tag "2.6.13" : encore une vraie release. Les widgets d'écran
/// d'accueil (« Prochains épisodes à voir », « Prochaines diffusions »,
/// « Épisodes récemment diffusés ») sont du Kotlin natif, un manifest et
/// des ressources — rien que Shorebird sache ajouter à un APK déjà
/// installé. Saveur mobile uniquement (android/app/src/mobile), la TV
/// n'embarque rien de tout ça. android_tv_version bumpé quand même, sans
/// quoi Shorebird saute silencieusement le flavor androidTv — le piège
/// déjà rencontré à la release 2.6.11.
/// À tenir à jour à CHAQUE push sur `carba-tv-changes`.
const otaChangelog = [
  OtaChangelogEntry(
    date: '02.01 21h51',
    title: 'Voix perdues sur les films en TrueHD 7.1 (En eaux très troubles) : '
        'quand la box ne sait pas transmettre le TrueHD, l\'app prend d\'office '
        'la piste AC3 de la même langue, ou Emby convertit le son.',
  ),
  OtaChangelogEntry(
    date: '02.01 14h18',
    patchNumber: 21,
    title: 'Accueil vide sur tablette et téléphone : l\'app pouvait rester '
        'bloquée « hors ligne » après une veille. Elle revérifie maintenant '
        'toute seule, et « Réessayer » aussi. Les épisodes en avant-première '
        '(Cauchemar en cuisine S17E1) ne sont plus « Aucun épisode chargé ».',
  ),
  OtaChangelogEntry(
    date: '02.01 13h29',
    patchNumber: 20,
    title: 'Avertissement avant de demander un titre déjà vu : bannière '
        '« DÉJÀ VU » ou « DE LA MERDE ! » et bouton « Télécharger quand '
        'même », comme dans Patoune TV.',
  ),
  OtaChangelogEntry(
    date: '02.01 09h44',
    patchNumber: 19,
    title: 'Les vieux films en AVI/XviD (comme The Last Descent) ne se figent '
        'plus : Emby les convertit pendant la lecture. Rangées « Since You '
        'Watched » renommées « Parce que tu as regardé ».',
  ),
  OtaChangelogEntry(
    date: '29.12 20h27',
    patchNumber: 18,
    title: 'Modes de tri en français partout (bibliothèques, favoris, '
        'chaînes, rangées d\'accueil), et rangée « Rewatch » renommée '
        '« À revoir ».',
  ),
  OtaChangelogEntry(
    date: '26.12 10h19',
    patchNumber: 17,
    title: 'Nouvel écran « Qui a vu quoi » (Réglages, compte admin) : films et '
        'épisodes vus, par bibliothèque et par personne, avec les nouveaux '
        'depuis ton dernier contrôle. Les fiches indiquent aussi la '
        'bibliothèque du fichier.',
  ),
  OtaChangelogEntry(
    date: '11.12 06h00',
    title: 'Films lourds (ex. Le Silence des agneaux) : Emby lisait l\'absence '
        'de plafond comme 1 Mb/s et transcodait tout ; CARBA TV annonce '
        'maintenant un plafond large, la vidéo reste en direct.',
  ),
  OtaChangelogEntry(
    date: '10.12 12h00',
    patchNumber: 15,
    title: 'TV en direct sur écran bas (box voiture) : plus d\'aperçu qui '
        'écrase la grille, un seul tap ouvre la chaîne en plein écran, '
        'barre latérale repliée au départ.',
  ),
  OtaChangelogEntry(
    date: '10.12 10h30',
    patchNumber: 14,
    title: 'Fichier abîmé en lecture directe (erreur « file source error ») : '
        'CARBA TV bascule seul en transcodage serveur à la même position, '
        'au lieu de s\'arrêter à 0.',
  ),
  OtaChangelogEntry(
    date: '08.12 19h40',
    title: 'Badge « +N » : simple rond comme le badge « vu ». Côté Patoune, '
        'seuls les vrais revisionnages comptent (cycles distincts).',
  ),
  OtaChangelogEntry(
    date: '08.12 19h00',
    title: 'Deuxième lecture : CARBA envoie maintenant l\'identifiant du '
        'compte à Patoune TV (Emby 4.11 refusait tous les jetons) — les '
        'badges +N et « Reprendre » s\'appuient enfin sur Patoune.',
  ),
  OtaChangelogEntry(
    date: '08.12 18h00',
    title: 'Deuxième lecture : badge « vu » vert (1 fois), bleu (+1) ou violet '
        '(+2 et plus) sur les épisodes ; « Reprendre » suit le cycle de '
        'Patoune TV au lieu du dernier épisode vu d\'Emby.',
  ),
  OtaChangelogEntry(
    date: '06.12 10h30',
    title: '« Continuer à regarder » vide corrigé : la liste reprend les '
        'entrées d\'Emby (dont les prochains épisodes de séries en cours) et '
        'y ajoute les films revus.',
  ),
  OtaChangelogEntry(
    date: '06.12 09h00',
    title: 'Accueil TV : le D-pad ne part plus en diagonale dans la grille des '
        'bibliothèques. « Continuer à regarder » montre aussi un film que tu '
        'revois (Emby l\'excluait parce qu\'il était déjà « vu »). Nouveau '
        'badge double coche « +1 », « +2 » sur les films et épisodes vus '
        'plusieurs fois (une vision = un visionnage terminé, un film vu en deux '
        'soirs compte une fois), et les dates de ces visions dans les détails. Les séries en cours '
        '(New York, Complément d\'enquête…) reviennent dans « Continuer à '
        'regarder ».',
  ),
  OtaChangelogEntry(
    date: '26.11 14h01',
    title: 'Widgets « séries à voir » : encore vides. Les trois tentatives '
        'précédentes se greffaient sur un moment d\'authentification, que '
        'ton téléphone ne traverse jamais. Le jeton est maintenant redéposé '
        'à chaque fois que tu reviens dans l\'app.',
  ),
  OtaChangelogEntry(
    date: '26.11 06h05',
    title: 'Widgets « séries à voir » : toujours vides après le premier '
        'correctif. Le jeton n\'était déposé qu\'au changement de serveur, '
        'pas à l\'ouverture normale de l\'app. Il l\'est maintenant aux '
        'trois moments où l\'app s\'authentifie, dont le démarrage.',
  ),
  OtaChangelogEntry(
    date: '25.11 16h32',
    title: 'Widgets « séries à voir » : ils restaient vides sur un '
        'téléphone déjà connecté. Le jeton dont ils ont besoin n\'était '
        'depose qu\'au moment d\'une nouvelle connexion — un moment qui '
        'n\'arrive jamais quand on est connecté depuis des mois. Il est '
        'maintenant rafraîchi à chaque démarrage de l\'app.',
  ),
  OtaChangelogEntry(
    date: '24.11 17h20',
    title: 'Nouveau : trois widgets pour l\'écran d\'accueil — prochains '
        'épisodes à voir, prochaines diffusions, épisodes récemment '
        'diffusés. Ils lisent le suivi de Patoune TV et se reconnaissent '
        'tout seuls grâce au compte Emby. Vraie release : réinstallation '
        'nécessaire, puis appui long sur l\'écran d\'accueil pour les '
        'poser.',
  ),
  OtaChangelogEntry(
    date: '19.11 13h12',
    patchNumber: 19,
    title: 'Lecture : après le correctif du générique, avancer jusqu\'au '
        'bout du fichier ne fermait plus le lecteur — il restait figé sur '
        'la dernière image et il fallait faire Retour. La sortie se '
        'bloquait elle-même le temps du marquage « vu ».',
  ),
  OtaChangelogEntry(
    date: '19.11 11h09',
    patchNumber: 16,
    title: 'Lecture : un épisode terminé au générique sortait quand même '
        'de la liste « Continuer à regarder »… puis y revenait. Le '
        'marquage « vu » partait avant le rapport d\'arrêt de la machine, '
        'qui réécrivait la position par-dessus. Piste trouvée par Sid : '
        'ça n\'arrivait que sur le DERNIER épisode disponible.',
  ),
  OtaChangelogEntry(
    date: '18.11 21h48',
    patchNumber: 14,
    title: 'Fiches Patoune TV : pastille « Vu » sur les films déjà '
        'regardés, badge « Disponible » sur ceux qu\'on possède déjà, la '
        'touche OK ouvre enfin les cartes Similaires/Recommandations sur '
        'TV, et une rangée Similaires vide disparaît au lieu de rester '
        'grise à vie.',
  ),
  OtaChangelogEntry(
    date: '18.11 14h31',
    patchNumber: 10,
    title: 'Lecture : atteindre le générique d\'un épisode le marque '
        'comme vu (il restait à 96 % et traînait dans « Continuer à '
        'regarder »). Demandes Patoune TV : le message d\'erreur après '
        'une demande a disparu — elle partait bien, c\'est la réponse qui '
        'était illisible.',
  ),
  OtaChangelogEntry(
    date: '17.11 18h17',
    title: 'Vignette noire sur les cartes « Continuer à regarder » : '
        'RÉSOLU après des semaines. L\'aperçu vidéo gardait sa surface '
        'au-dessus de la carte quand la série n\'avait pas de générique. '
        'Release 2.6.12 (mobile) / 2.6.8 (TV) — code natif, réinstallation '
        'nécessaire.',
  ),
  OtaChangelogEntry(
    date: '17.11 12h59',
    patchNumber: 25,
    title: 'Patoune TV remplace Seerr partout : connexion directe sans '
        'passer par le plugin du serveur, nom et logo corrects, liens '
        'débloqués, onglet Découverte remis, choix du dossier et retour '
        'visible quand une demande part.',
  ),
  OtaChangelogEntry(
    date: '17.11 06h19',
    patchNumber: 21,
    title: 'D-pad : page des séries (gauche/droite suivent enfin l\'index '
        'réel), navigateur de dossiers aligné sur les favoris, et remontée '
        'possible depuis les détails d\'une série.',
  ),
  OtaChangelogEntry(
    date: '16.11 21h58',
    patchNumber: 16,
    title: 'Fiche série : pistes audio et sous-titres affichées sur TOUS '
        'les épisodes, pas seulement celui mis en avant. Décalage des '
        'sous-titres : ne repart plus à zéro en pleine lecture, se pilote '
        'à gauche/droite sur TV, et sa fenêtre ne masque plus les '
        'sous-titres qu\'on règle.',
  ),
  OtaChangelogEntry(
    date: '16.11 15h32',
    title: 'Le volume mémorisé est réellement appliqué à la reprise. '
        'Bannière d\'accueil descendue sur TV et sur mobile.',
  ),
  OtaChangelogEntry(
    date: '06.11 12h39',
    title: 'Télécommande intégrée : écran dédié avec choix parmi trois TV, '
        'carré tactile pour la navigation, sélecteurs audio / sous-titres '
        '/ chapitres. Barre de navigation : télécommande et bibliothèques '
        'épinglables, position réglable par appareil.',
  ),
  OtaChangelogEntry(
    date: '05.11 14h31',
    title: 'Sous-titres : fenêtre de décalage séparée avec bouton '
        'rafraîchir, et recherche Bazarr utilisable au D-pad.',
  ),
  OtaChangelogEntry(
    date: '04.11 12h42',
    title: 'D-pad : miniature d\'aperçu des épisodes atteignable sur les '
        'pages de séries, curseur de décalage exclu du parcours (il '
        'bloquait la navigation).',
  ),
  OtaChangelogEntry(
    date: '03.11',
    title: 'Lecture : en mode zoom "rogner" (autoCrop), un conteneur '
        'portrait contre une vidéo au format paysage faisait un sur-zoom '
        'massif (~3,8x) au lieu du léger recadrage prévu - plafonné, '
        'retombe sur un affichage ajusté normal au-delà. Nécessite une '
        'réinstallation (code natif Android).',
  ),
  OtaChangelogEntry(
    date: '03.11',
    title: 'Réglages > Apparence des sous-titres : le panneau est '
        'maintenant semi-transparent pour voir les vrais sous-titres en '
        'fond pendant le réglage taille/position/couleur.',
    patchNumber: 4,
  ),
  OtaChangelogEntry(
    date: '03.11',
    title: 'Lecteur mobile : le mode portrait n\'était plus bloqué en '
        'paysage forcé. Décalage ST/audio : curseur ajouté (plage visuelle '
        'plafonnée à ±15s pour rester précis). Sous-titres : recherche '
        'directe via Bazarr quand configuré (Réglages > Intégrations), '
        'français+anglais automatique, plus seulement via Emby.',
    patchNumber: 3,
  ),
  OtaChangelogEntry(
    date: '29.10',
    title: 'Lecture : nouveau plafond de débit séparé pour les données '
        'cellulaires (Réglages > Lecture vidéo) - celui réglé pour la '
        'voiture ne pénalisait plus le WiFi/bureau par la même occasion.',
  ),
  OtaChangelogEntry(
    date: '29.10',
    title: 'Accueil : les tuiles de "Mes bibliothèques" ne mettaient '
        'jamais à jour le fond d\'écran ambiant en focus/survol, '
        'contrairement aux autres rangées.',
  ),
  OtaChangelogEntry(
    date: '29.10',
    title: 'Accueil : grille "Mes bibliothèques" - chevauchement/espaces '
        'vides au dépliage/repliage corrigés (cache de hauteur pas '
        'resynchronisé), chevron désormais atteignable au D-pad TV depuis '
        'la première ligne de la grille.',
  ),
  OtaChangelogEntry(
    date: '29.10',
    title: 'Vignettes : une image qui échouait à charger (juste après la '
        'lecture par exemple) restait noire définitivement - un seul '
        'nouvel essai automatique après un court délai, avant de retomber '
        'sur l\'icône de remplacement.',
  ),
  OtaChangelogEntry(
    date: '29.10',
    title: 'Lecture : longue attente/blocage au lancement d\'un épisode en '
        'EAC3 multicanal sur enceinte Bluetooth - la sonde de capacités '
        'audio annonçait le passthrough EAC3/AC3/DTS/TrueHD disponible en '
        'Bluetooth (jamais vrai en pratique), la vraie tentative échouait '
        'et retentait plusieurs fois avant d\'abandonner en stéréo. '
        'Nécessite une réinstallation (code natif Android).',
  ),
  OtaChangelogEntry(
    date: '28.10 22h40',
    patchNumber: 13,
    title: 'Bibliothèque : le bouton tous/vu/non-vu perdait le focus après '
        'chaque bascule (fallait remonter au D-pad pour re-toggler).',
  ),
  OtaChangelogEntry(
    date: '28.10 22h34',
    patchNumber: 13,
    title: 'Accueil : chevron pour replier "Voir plus" des bibliothèques - '
        'le geste de retour natif ne le fermait pas, obligeant à sortir de '
        'l\'app.',
  ),
  OtaChangelogEntry(
    date: '28.10 22h22',
    patchNumber: 13,
    title: 'Fond d\'écran : ne restait plus noir au retour d\'une fiche '
        'série/détail quand la sélection n\'avait pas changé (accueil et '
        'grille de bibliothèque).',
  ),
  OtaChangelogEntry(
    date: '28.10 22h18',
    patchNumber: 13,
    title: 'Réglages bibliothèques/studios : bouton Enregistrer mis en '
        'avant (gros bouton), Tout sélectionner réduit en dessous.',
  ),
  OtaChangelogEntry(
    date: '28.10 22h14',
    patchNumber: 13,
    title: 'Réglages bibliothèques/studios : les cases à cocher ne '
        'répondaient plus au D-pad TV (fonctionnaient seulement au tactile).',
  ),
  OtaChangelogEntry(
    date: '28.10 22h10',
    patchNumber: 13,
    title: 'Accueil : grille "Mes bibliothèques" - espacement des tuiles au '
        'focus et saut D-pad BAS en diagonale corrigés.',
  ),
  OtaChangelogEntry(
    date: '28.10 21h59',
    patchNumber: 13,
    title: 'Diagnostics : "Send report to NAS" essaie maintenant l\'IP du '
        'réseau local en premier (marche depuis la TV, pas seulement le '
        'téléphone via Tailscale).',
  ),
  OtaChangelogEntry(
    date: '28.10 21h39',
    patchNumber: 13,
    title: 'Accueil : tuiles "Mes bibliothèques" rectangulaires, titre en '
        'dessous comme Continuer à regarder (au lieu du carré avec le nom '
        'par-dessus).',
  ),
  OtaChangelogEntry(
    date: '28.10 21h17',
    patchNumber: 13,
    title: 'Logo Moonfin au lancement et sur les écrans serveur remplacé '
        'par celui de CARBA TV (oublié lors du nettoyage de ce matin).',
  ),
  OtaChangelogEntry(
    date: '28.10 20h38',
    patchNumber: 13,
    title: 'Lecteur : chapitres affichés en bande de miniatures sous la '
        'barre (comme Emby), au lieu d\'une fenêtre flottante.',
  ),
  OtaChangelogEntry(
    date: '28.10 19h57',
    patchNumber: 13,
    title: 'Lecteur TV : restructuré pour mettre lecture/pause au-dessus '
        'de la barre de progression (comme sur mobile), au lieu de les '
        'mélanger avec les icônes de la rangée du dessous.',
  ),
  OtaChangelogEntry(
    date: '28.10 17h07',
    patchNumber: 13,
    title: 'Lecteur : la barre de contrôle restait parfois bloquée '
        'affichée au lieu de disparaître après quelques secondes.',
  ),
  OtaChangelogEntry(
    date: '28.10 15h07',
    patchNumber: 13,
    title:
        'Patch OTA : bouton "Redémarrer maintenant" après téléchargement '
        'd\'un patch - plus besoin de fermer/rouvrir l\'app à la main '
        '(redémarrage natif du processus). Nécessite cette réinstallation '
        'une fois (code natif ajouté), les patchs suivants redeviendront '
        'normaux.',
  ),
  OtaChangelogEntry(
    date: '28.10 13h07',
    patchNumber: 13,
    title:
        'Lecteur : lien "Apparence des sous-titres" dans le sélecteur de '
        'piste (comme Emby), ouvre l\'écran de personnalisation existant.',
  ),
  OtaChangelogEntry(
    date: '28.10 11h59',
    patchNumber: 13,
    title:
        'Lecteur : la barre ne garde plus que sous-titres/audio/chapitres '
        'directement visibles - tout le reste (vitesse, zoom, cast, info...) '
        'est maintenant regroupé dans le bouton réglages (comme Emby).',
  ),
  OtaChangelogEntry(
    date: '28.10 09h37',
    patchNumber: 13,
    title: 'Diagnostics : nouveau bouton "Send report to NAS", envoi direct '
        'via Tailscale, en plus de l\'envoi serveur existant.',
  ),
  OtaChangelogEntry(
    date: '28.10 07h10',
    title:
        'Réglages > À propos nettoyé : retiré tout ce qui pointait vers le '
        'projet Moonfin amont (vérif de mise à jour GitHub, lien code '
        'source, signaler un problème, Discord, soutenir Moonfin, licences, '
        'politique de confidentialité, bandeau de mise à jour flottant) + '
        'logo remplacé par celui de CARBA TV.',
  ),
  OtaChangelogEntry(
    date: '27.10 15h32',
    title:
        'Sous-titres : le mode "Langue étrangère" active enfin les pistes '
        'forcées quand l\'audio est déjà dans la langue préférée (ex: passage '
        'en langue étrangère au milieu d\'un film).',
  ),
  OtaChangelogEntry(
    date: '27.10 09h56',
    title:
        'Fiche série : saison correctement affichée + rangée de boutons '
        'accessible sans scroll sur mobile.',
  ),
  OtaChangelogEntry(
    date: '27.10 07h52',
    title: 'Base de la version 2.6.3 (vraie release, réinstallation faite).',
  ),
];
