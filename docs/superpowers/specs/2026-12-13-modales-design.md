# Modales : créer, regarder et modifier un monitor sans quitter la liste

Design court, approuvé le 13 décembre 2026 (approche A). Intermède entre les tâches 2 et
3 du plan « Organisations et droits ».

## Intention

L'utilisateur veut une expérience moderne et riche : depuis la liste, un monitor s'ouvre en
fiche dans une modale, avec un bouton pour l'ouvrir en grand, et les formulaires s'ouvrent
aussi en modale. C'est aussi l'occasion de montrer `esw-patch` et `handleParams` dans la
vitrine de Roost, que Vigie n'utilisait pas encore.

## Approches

- **A, retenue : une URL par modale.** La liste lit sa modale dans l'URL. Le bouton retour
  la ferme, un rechargement la rouvre, et le lien se partage. La fiche montre toutes les
  données du monitor.
- **B, écartée : des modales préparées dans la page, sans JavaScript**, comme celle de la
  suppression. Pas d'URL, une fiche réduite aux données de la liste, et la modification
  reste une page à part.

## Ce qui est décidé

- **Les URL, toutes sur la page live de la liste :**
  - `/monitors?new` : le formulaire de création ;
  - `/monitors?peek=<id>` : la fiche, avec les mêmes données que la page du monitor ;
  - `/monitors?edit=<id>` : le formulaire de modification, validé pendant la saisie.
- **Ouvrir en grand :** chaque modale mène à sa page complète, qui existe déjà :
  `/monitors/new`, `/monitors/<id>` et `/monitors/<id>/edit`. *(Choix de Claude : ma
  proposition mettait la modification sur `/monitors/<id>?edit`. Garder toutes les modales
  sur la liste évite de traiter la modification dans deux pages live.)*
- **Après un enregistrement,** la modale passe à la fiche du monitor créé ou modifié. Après
  une suppression, elle se ferme.
- **Une observer** ouvre la fiche, mais `?new` et `?edit` ne lui ouvrent rien. Les boutons
  Edit et Delete n'apparaissent pas.
- **Une URL inutilisable,** comme un id inconnu ou le monitor d'une autre organisation,
  n'ouvre rien et ne lève pas d'erreur : la barre d'adresse montre déjà l'URL.
- **Le formulaire de création** sort de la liste et passe dans la modale. Un bouton
  « New monitor » l'ouvre.
- **Technique :**
  - un seul `<dialog id="monitors-modal">` pour toutes les modales de la liste. ESW
    garde ainsi la modale ouverte quand on passe de la fiche au formulaire ;
  - un hook JS `Modal`, écrit par l'utilisateur, appelle `showModal()`. ESW n'ouvre pas en
    mode modal un `<dialog>` rendu par le serveur. Quand la modale se ferme, par Échap par
    exemple, le hook envoie `close-modal`, et la page retire la modale de l'URL ;
  - la croix et « Cancel » sont des liens `esw-patch`.

## Partage du travail

- **L'utilisateur :**
  - dans `MonitorsLive` : `handleParams`, l'état `modal`, et les événements `save` et
    `close-modal` ;
  - le déplacement du chargement de la page d'un monitor vers `MonitorShowView.load` ;
  - le hook `Modal`.
- **Claude :**
  - les composants `Modal` et `MonitorFacts`, la fiche, le mode live de `MonitorForm` ;
  - les templates, le CSS et les tests.

## Hors champ

- La page complète d'un monitor garde sa modification en page à part
  (`/monitors/<id>/edit`).
- La tâche 6 remplacera « Delete » par « Archive », avec une raison, dans la modale de
  confirmation.
