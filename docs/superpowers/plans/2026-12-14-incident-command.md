# Refonte « Incident command » : suivi

Conception : `docs/superpowers/specs/2026-12-14-incident-command-design.md`.

Chaque lot est validé dans le scratch, copié dans le repo, compilé et testé, puis commité
après validation de l'utilisateur.

## Lot 1 : fondations et coque (14/12, fait, à valider)

- `vigie.css` réécrit :
  - les tokens clairs et sombres ; l'app suit le réglage du système, et la page de
    statut, les abonnements et le post-mortem restent sur papier (`body.light`) ;
  - Mona Sans et Martian Mono, chargées depuis Google Fonts pour l'instant ;
  - tous les composants existants restylés.
- `layout.esw` : une barre latérale avec la marque, l'organisation (ou son sélecteur),
  les liens avec leurs icônes, et le lecteur avec son rôle. Sous 1180 px, elle devient une
  barre en haut.
- `LayoutView` : `theme`, `isPublic`, `showsApp`, `role`, `initials(_:)`.
- Les tests qui lisaient `<summary>Acme</summary>` lisent le nouveau sélecteur.

## Lot 2 : le bandeau Now (14/12, fait, à valider)

- `NowRail` charge les incidents en cours de l'organisation : qui les a, quand Vigie
  prévient les admins. Ceux que personne n'a viennent d'abord, l'escalade la plus proche
  en premier, puis les autres par ancienneté.
- `NowRailView` (`rail/now_rail.esw`) : calme, ou en alerte avec ses tickets, « Take »,
  la mèche, et « N more down ».
- Le plug `fetchNowRail()` (sur les GET de l'app) et le layout, qui rend le bandeau
  au-dessus de la barre latérale.
- `RailController.stream` (`GET /rail/stream`) : du SSE, abonné à `rail:<org>`, avec les
  changements groupés et un ping toutes les 25 s. Il s'arrête si le lecteur n'est plus
  membre.
- `NowRail.changed(_:)` part de `MonitorEvent.broadcast` quand un statut change (ouverture,
  rétablissement, prise, clôture, archivage, maintenance), et de l'escalade.
- `POST /incidents/:id/take` (`IncidentController.take`) prend l'incident si personne ne
  l'a (`take(_:onlyIfNobodyHasIt:)`), puis ouvre sa war room.
- `Public/js/rail.js` : un `EventSource` par onglet, fermé quand l'onglet est caché ; les
  chronos, la mèche et l'heure UTC chaque seconde ; le ticket de la war room soudé à la
  page ; le focus gardé quand le bandeau est remplacé.
- La bannière « N are down » de la liste est retirée.
- Tests : `NowRailTests` (ordre, Take selon le rôle, faces calme et longue, course entre
  deux responders, ce qui déclenche une mise à jour).
- FRICTIONS #78 (rien de live dans le layout), #79 (un événement SSE ne peut pas contenir
  de saut de ligne).

## Lot 3 : la liste des moniteurs (14/12, fait, à valider)

- `MonitorsContext.board(upPage:foldUp:since:)` remplace `page` et `summary`. Il charge
  tous les moniteurs down, en maintenance et pas encore vérifiés, puis ceux qui sont up :
  une page de 25 par nom, ou, repliés tant que quelque chose est down, les 3 qui ont
  échoué le plus récemment, sauf s'ils tiennent tous en vue. Il donne aussi la fin de chaque maintenance et la latence
  médiane des moniteurs up.
- `MonitorsLive` garde `upPage` et `showAllUp` (`?page=`, `?up=all`, `?up=few`). Une page
  au-delà de la première déplie les moniteurs up. Il charge aussi le `NowRail` et range
  les down dans l'ordre du rail.
- Le décompte (Down avec « N not taken yet », In maintenance avec « Last one ends at »,
  Not checked yet, Up avec la latence médiane), puis la carte de la flotte : un point
  par moniteur, les pires d'abord, 290 au plus.
- La table a un `<tbody>` par état, avec son en-tête et son compte. Les pastilles de
  statut de chaque ligne et de l'en-tête sont retirées.
- `MonitorRow` : glyphe, nom, cible, raison ; « Who has it » (« Nobody yet », sa mèche
  et « Admins alerted at », ou l'avatar et « Took it at ») ; `Spark`, des barres hautes
  comme la latence, avec la dernière latence à côté ; l'uptime sur une heure. Une
  ligne down a un liseré rouge à gauche.
- Repliés, les moniteurs up finissent sur « N more up » et « Show all up monitors » ;
  dépliés, l'en-tête du groupe propose « Fold them ».
- En dessous de 960 px, chaque ligne devient une carte. Sur téléphone, le décompte
  passe en 2 × 2.
- `NowRail.Ticket.takenAt` : la dernière prise de l'incident.
- L'escalade passe par `MonitorEvent.broadcast`, qui prévient la liste et le rail.
  `rail.js` fait avancer les mèches de toute la page.
- Tests : `monitorsListPages` réécrit (repli, dépliage, pages), `foldedUpFailedLast`,
  `listSaysWhoHasIt`. `railChanges` vérifie aussi l'événement de la liste.
- FRICTIONS #80 (un test ne peut pas écouter les événements d'une page live).

## Lot 4 : la war room (14/12, fait, à valider)

- **En-tête** : fil d'Ariane, nom du moniteur en titre avec l'état de l'incident (« Ongoing
  incident », « Recovered, not closed », « Closed »), la cible, l'heure d'ouverture et les
  présents en pile d'avatars.
- **Console** (à droite, en encre, collante) :
  - le chrono (le hook `RoomClock` le fait avancer chaque seconde, comme « now » et « in N
    min » dans la frise) ;
  - pourquoi ça tombe et la dernière vérification, ou l'heure de reprise ;
  - ce que voient les clients, avec les quatre étapes de la status page ;
  - qui l'a, ou « Nobody yet » avec la mèche jusqu'à l'alerte des admins ;
  - Take, Write a note, Post an update et Close without recovery.

  Une fois l'incident clos : la cause, le post-mortem et le Markdown.
- **Frise** : du plus ancien à maintenant, puis ce que Vigie a prévu (l'alerte des
  admins). Elle distingue les événements de Vigie, les personnes (initiales), les notes
  internes en bulles, les mises à jour publiques en carte avec leur étape, et les
  alertes livrées repliées.
- **Écrire** : la note interne et la mise à jour publique séparées. L'étape se choisit
  par quatre boutons radio, et la plus probable est cochée.
- **Téléphone** : la console passe au-dessus de la frise. Tant que personne n'a
  l'incident, Take reste collé en bas de l'écran.
- **Défauts du lot 2 corrigés** :
  - le flash a maintenant la largeur de la war room, qui utilise `.container` ;
  - en sombre, le ticket « here » a un liseré rouge en haut et des bords.
- Le hook `Elapsed`, devenu inutile, est retiré.

## Lot 5 : le reste, et une revue en aveugle (14/12, en cours)

- **Page moniteur** : même en-tête que la war room. Edit et Archive passent en haut. Tant
  qu'un incident est ouvert, un bandeau dit depuis quand, qui l'a, et mène à la war room
  (en jaune « take » si personne ne l'a).
- **Post-mortem** : la colonne des heures passe à 124 px. « 2026-12-14 15:22 » chevauchait
  l'auteur, un défaut antérieur à la refonte.
- **Escalade** : écrire la démo a montré qu'un job d'escalade perdu laissait l'incident
  sans alerte. `EscalateOverdueIncidentsJob` balaie chaque minute les incidents dus que
  personne n'a escaladés.
- **Revue en aveugle** : un sous-agent a critiqué les captures de toutes les pages
  (bureau, téléphone, sombre). Il a relevé 6 bloquants, 15 majeurs et 16 mineurs.
  - **Faux, ou dus aux captures** : la liste « calm » venait d'une capture d'avant le
    lot 3. Le Take sur téléphone était collé en bas d'un cadre de 3000 px. La modale
    était ouverte sans fond. Les messages identiques venaient de la fixture.
  - **Corrigés** :
    - le bandeau disait « All up » alors qu'un moniteur était tombé (incident clos sans
      reprise) ;
    - la console disait « Customers see nothing yet » alors que la status page montre
      le moniteur en panne ;
    - les heures sont partout en UTC sur 24 h : clôture, page moniteur, audit ;
    - « Admins alerted at » est devenu « Alerts the admins at » pour une alerte à venir ;
    - la ligne « now » de la frise affiche l'heure, et l'heure prévue porte « UTC » ;
    - le post-mortem regroupe les alertes livrées en une ligne qui nomme les
      destinataires ;
    - le rapport est trié du pire au meilleur ;
    - l'audit dit l'action en clair, la clé en petit dessous ;
    - sur le post-mortem, `body.light` remettait la hauteur du bandeau à 0 ;
    - sur téléphone, le ticket de la war room ouverte revient dans le champ.
  - **À décider** (questions produit) :
    - les admins, alertés par l'escalade, ne peuvent ni prendre ni réassigner ;
    - les noms affichés : des emails partout ;
    - un nom public par moniteur sur la status page ;
    - mot de passe oublié ;
    - Take depuis la page moniteur ;
    - un libellé pour les chronos du bandeau ;
    - un en-tête plus compact sur téléphone ;
    - l'aperçu rapide sur téléphone ;
    - la page Organisation et Archive dans un menu ;
    - les sections Impact et Actions du post-mortem.

## Rendre le showcase visible (14/12)

- `README.md` décrit l'app, comment la lancer et comment elle est construite, avec des
  captures dans `docs/screenshots/`.
- `Seeds/dev.sql`, écrit par `scripts/demo_seed.py`, est la démo que charge
  `roost db setup` : Acme Cloud, 7 personnes, 15 moniteurs et un mois d'incidents, datés à
  partir du chargement. `DemoSeedTests` la charge et ouvre chaque page.
- `docs/frictions-tri.md` trie les 30 frictions encore à signaler.

## Lot 6 : les questions produit, tranchées sur l'état de l'art (14/12)

L'utilisateur a demandé de trancher « au mieux selon l'état de l'art ». Le planning
d'astreinte (on-call) vient ensuite ; il décidera qui est alerté, ce lot ne touche pas
aux alertes.

- **6a. Qui agit.** Comme PagerDuty (admin, manager et responder agissent, observer
  lit) : `actOnIncident` passe aux admins. Ils sont alertés par l'escalade, ils doivent
  pouvoir prendre. Comme le « Reassign » de PagerDuty et le « lead » d'incident.io : on
  peut **confier** l'incident à un membre qui agit, avec un mot pour lui. Le flux le dit
  (nouvelle entrée `handed_over`), et le nouveau titulaire reçoit un mail.
- **6b. Des noms, pas des emails.** `users.name`, demandé à l'inscription et à
  l'invitation, modifiable sur une page `/account` (qui change aussi le mot de passe).
  Partout où une personne apparaît, son nom ; l'email reste dans la liste des membres et
  dans l'audit, qui est un registre. Le flux fige le nom de l'auteur
  (`incident_entries.author_name`), comme il fige déjà son email et son rôle.
- **6c. Mot de passe oublié**, selon l'OWASP (Forgot Password Cheat Sheet) :
  - la même réponse, que le compte existe ou non ;
  - un jeton aléatoire, gardé haché, valable 1 h et une seule fois ;
  - un mot de passe changé ferme toutes les sessions, et l'utilisateur reçoit un mail ;
  - pas de connexion automatique, et des demandes limitées en débit.
- **6d. La status page choisit ce qu'elle montre.** Comme les composants de Statuspage :
  chaque moniteur a « Show on the status page » et un nom public facultatif. Un
  moniteur caché n'y apparaît pas, et sa war room ne propose pas de mise à jour
  publique. Sur téléphone : 30 minutes de barres au lieu de 60, comme Statuspage
  réduit ses 90 jours à 30.
- **6e. Le post-mortem**, d'après le modèle du livre SRE de Google : une section
  **Impact**, écrite après coup, et des **actions de suivi**, chacune avec un titulaire
  et cochée une fois faite. Les deux vont dans l'export Markdown.
- **6f. Le reste** :
  - Take depuis le bandeau de la page moniteur ;
  - un libellé pour les chronos du bandeau ;
  - sur l'aperçu rapide, un lien vers la war room, et sur téléphone la page elle-même
    au lieu de la modale ;
  - des en-têtes plus compacts sur téléphone, avec des cibles d'au moins 44 px ;
  - Archive dans un menu ;
  - les emails qui se coupaient aux tirets ;
  - « since » dans le rapport, pour un moniteur ajouté en cours de mois ;
  - le contraste de la console et de la navigation en sombre.

**Fait (14/12), dans le scratch puis le dépôt, 170 tests verts :**

- **6a.** Les admins prennent, confient et ferment. « Hand over… » dans la war room
  (modale : un membre qui agit, un mot facultatif), l'entrée `handed_over` dans le flux et
  le post-mortem, le mail `HandoverMail` par la file d'alertes.
- **6b.** `users.name` (inscription, invitation, `/account`), `incident_entries.author_name`
  figé ; noms et initiales dans le bandeau, la liste, la présence, la war room et le
  post-mortem.
- **6c.** `/auth/reset` : même réponse et même délai que le compte existe ou non, jeton haché
  d'une heure à usage unique, toutes les sessions fermées et un mail « changed », 10
  demandes par 15 min, `Referrer-Policy: no-referrer`.
- **6d.** `monitors.on_status_page` (nullable, `nil` = affiché, voir FRICTIONS #83) et
  `monitors.public_name`. Le formulaire : deux radios et « Name customers read ». La
  status page et les mails aux abonnés filtrent et renomment ; la war room d'un moniteur
  caché dit « Not shown there », et `publish` refuse.
- **6e.** `incidents.impact` et la table `follow_ups` (titulaire facultatif, `done_at`,
  `done_by`). Sur le post-mortem, admins et responders écrivent l'impact et ajoutent ou
  cochent les actions ; les observers lisent. L'export Markdown a « Impact » et
  « Follow-ups » en cases `- [x]`.
- **6f.** Tout le reste ci-dessus, plus : Rename et New organization dans le même menu ⋯
  que Archive ; les adresses (URL, email) sur une ligne avec ellipse et `title` ; sur
  téléphone, la date d'arrivée des membres porte « Joined ».

## Lot 7 : chercher, ranger, des onglets (15/12)

Demandé : chercher, filtrer et trier les moniteurs et le journal d'audit ; mettre les
archivés ailleurs ; ne plus proposer la status page dans la liste, puisqu'elle est dans le
menu ; des onglets pour l'organisation. Ensuite, le planning d'astreinte.

**Fait (15/12), dans le scratch puis le dépôt, 178 tests verts :**

- **7a. La liste des moniteurs.** `MonitorFilter` (`?q=`, `?status=`, `?kind=`,
  `?sort=`) : la recherche lit le nom et l'adresse (`ILIKE`), le type garde HTTP ou
  heartbeat, et chaque groupe se trie par urgence (l'ordre du rail), par nom, du plus lent
  ou du plus récent. Les compteurs du haut deviennent des boutons (`aria-pressed`) qui
  montrent un état seul ; les autres pâlissent. La barre filtre pendant la frappe
  (`esw-change`, 250 ms) et met l'URL à jour sans entrée d'historique (`patch(replace:)`).
  Une URL sans clé garde la valeur en cours, pour qu'ouvrir et fermer une modale ne perde
  pas la recherche. Une liste filtrée ne se replie jamais. Le pager garde le filtre.
- **7b. Les archivés** quittent la liste pour `/monitors/archived` : qui, quand, pourquoi
  (l'événement d'audit), 25 par page. Un lien discret sous la liste y mène.
- **7c.** La carte « public status page » de la liste est retirée.
- **7d. Les onglets de l'organisation** : Members (`/organization`), Escalation
  (`/organization/escalation`, avec « Who gets alerts »), API tokens
  (`/organization/tokens`, admins) et Audit log (`/organization/audit`, admins et
  observers). Les trois premiers sont la même page live (patch), le journal en est une
  autre (navigate). Les modales se ferment sur leur onglet. Le lien « Audit log » quitte
  la barre latérale ; `/audit` redirige.
- **7e. Le journal d'audit** : `AuditFilter` (`?q=`, `?who=`, `?what=`, `?from=`, `?to=`,
  `?order=oldest`), tout dans l'URL. La recherche lit l'auteur, l'action, les détails et
  le nom lisible de l'action (« Archived a monitor »). « Export these as CSV » exporte ce
  que montre le journal, toutes pages, depuis le premier jour de l'organisation sans
  dates ; l'export note son filtre dans le journal.
- FRICTIONS #84 (pas d'`ILIKE` sur une colonne nullable, ni de `where(sql:)`) et #85
  (une URL que `LiveLocation` relit à l'identique : le `+`).
- La graine de démo écrit les identifiants d'audit en minuscules : la recherche de
  l'archivage les lit dans les deux casses.

## Avant la prod

- Héberger les polices au lieu de Google Fonts.
