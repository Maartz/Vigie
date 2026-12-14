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

## Lots 3 à 5

À faire, comme décrits dans la conception : la liste des moniteurs, la war room, puis
le reste et une revue en aveugle.

## Avant la prod

- Héberger les polices au lieu de Google Fonts.
