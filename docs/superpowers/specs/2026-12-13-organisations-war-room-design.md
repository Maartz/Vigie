# Organisations, droits et war room d'incident : design

Date : 2026-12-13. Projet : Vigie, l'app vitrine de Roost (swift-roost 3.6.0, ESW 1.15.0).

## Intention

Quand un monitor tombe, plusieurs personnes doivent pouvoir se coordonner dans une salle
partagée : voir qui est là, qui prend l'incident, échanger des notes, clore l'incident avec
sa cause.

Le fil d'un incident peut servir de pièce dans une démarche qualité (CAPA, modification de
SOP). Il faut donc toujours savoir **qui a fait quoi, quand, et avec quel rôle**. C'est le
besoin qui commande tout le reste.

Vigie n'a aujourd'hui aucune notion d'équipe : chaque monitor appartient à un seul compte.
Le projet a donc deux parties :
1. **organisations et droits**, la fondation ;
2. **la war room**, construite dessus.

Pour Roost, le projet montre l'authentification, le filtrage des données par organisation,
les invitations par mail, une migration de données, puis les Channels et Presence.

## Objectifs

- Un compte est une identité, sans droit en soi. Les droits viennent d'un **rôle dans une
  organisation**.
- Trois rôles fixes, exclusifs dans une organisation : `admin`, `responder`, `observer`.
- Un intervenant peut être **externe**, et membre de plusieurs organisations.
- Chaque action qui change quelque chose laisse une trace **en ajout seul** : qui, quoi,
  quand, et pourquoi pour les actions sensibles.
- Une war room par incident : fil horodaté et signé, prise en charge, notes, clôture avec
  cause, et la liste des présents en direct.

## Non-objectifs (pour cette fois)

- Des équipes ou des sous-groupes à l'intérieur d'une organisation.
- Limiter un externe à certains monitors (moindre privilège plus fin).
- Des rôles configurables.
- La signature électronique au sens réglementaire, le SSO, le 2FA.
- L'historique de qui a regardé la salle : Presence reste éphémère.
- Modifier ou supprimer une note.
- Un super-admin global, ou la suppression d'un compte.
- La présence partagée entre plusieurs serveurs : Vigie tourne sur un seul serveur.
- Un export du fil pour une CAPA. Ce sera une suite naturelle, mais pas dans ce projet.

## Anti-objectifs : un échec, même si ça marche

- Un compte partagé, comme un « compte admin » commun. On perdrait l'identité de l'acteur.
- Une action qui efface l'historique : suppression en cascade, note modifiée, membre supprimé.
- Un admin qui apparaît comme acteur dans le fil d'un incident.
- Une invitation transférée qui ouvre l'accès à un autre compte que celui invité.

## Contraintes

- **Versions :** Roost 3.6.0, Swift 6 en mode strict, PostgreSQL. Pas de déploiement : on
  développe en local.
- **Presence ne marche qu'avec les Channels**, pas avec les pages live : `Presence.track`
  prend un `ChannelSocket`. Le client est `phoenix.js`, chargé depuis le CDN comme Chart.js
  (friction #46). La page live et le channel coexistent donc sur la page de la salle.
- **`esw-ignore`** sur un élément empêche la page live de réécrire son contenu. Le bloc des
  présents, rendu en JS, en a besoin.
- **Noms des topics :** les broadcasts des channels passent par la PubSub de l'app. Le
  topic de la page live et celui du channel doivent donc avoir des préfixes distincts :
  `incident-feed:<id>` pour la page, `incident:<id>` pour le channel.
- **Les checks sont purgés après 7 jours** (`PruneChecksJob`). Le fil d'un incident ne doit
  pas en dépendre : il garde ses propres entrées.
- **Méthode de travail :**
  - l'utilisateur code tout le Swift : modèles, contextes, jobs, routes, contrôleurs,
    pages live (état et événements), le channel et `authenticateSocket`, les migrations, y
    compris SQL, et le texte des mails. Il code aussi les hooks JS, dont celui de Presence,
    comme il a codé celui de Chart.js ;
  - Claude écrit les tests, les templates ESW (balisage), le CSS, et tient FRICTIONS.md à
    jour.

## Approches envisagées

**Archiver un monitor dont l'incident n'est pas clos** (tranché par l'utilisateur).
- **Retenue :** un responder peut clore un incident non rétabli, avec une cause, et
  l'archivage attend la clôture. Le responder signe la décision, et l'admin n'agit jamais.
- Rejetée : un archivage qui clôt tout seul. Il ferait signer l'admin, ou cacherait la
  personne derrière « Vigie ».
- Rejetée : refuser l'archivage tant que l'incident n'est pas rétabli. L'incident resterait
  coincé à jamais.

**Qui entre dans la salle ?**

| Approche | Verdict |
|---|---|
| Lien d'invitation par incident | Rejetée : chacun agit sous son compte, mais rien ne contrôle qui entre, ni ne trace qui a donné l'accès. |
| Salle publique, comme la page de statut | Rejetée : des participants anonymes, incompatibles avec la traçabilité. |
| Membres par monitor | Dépassée : ne couvre ni la séparation admin / intervenant ni les externes. |
| **Organisations, adhésions et rôles fixes** | **Retenue :** couvre la séparation des rôles, les externes et l'audit. |

**Forme des rôles.**
- Un rôle unique par adhésion (**retenu**) : la règle « un admin n'agit jamais » est garantie
  par construction.
- Des capacités cumulables : rejetées, parce qu'elles laissent une même identité être admin
  et intervenante.
- Conséquence assumée : une personne qui cumule les deux fonctions a deux comptes. C'est la
  pratique habituelle pour les comptes à privilèges.

**Presence dans la salle.**
- Un Channel avec un hook JS est la seule voie dans Roost 3.6.0. Dans Phoenix, une LiveView
  peut suivre la présence directement : à noter en friction.

## Modèle de données

```
users             inchangée : identité (email, mot de passe). Jamais supprimée.

organizations     id uuid, name, created_at

memberships       id uuid, organization_id, user_id,
                  role (admin | responder | observer), external bool,
                  invited_by (user_id, null pour le créateur), created_at,
                  deactivated_at null
                  unique (organization_id, user_id). Jamais supprimée.

invitations       id uuid, organization_id, email, role, external,
                  token_hash, invited_by, created_at, expires_at,
                  accepted_at null, revoked_at null

monitors          user_id remplacé par organization_id ; archived_at null.
                  Plus aucune suppression : un monitor s'archive.

incidents         + assignee_id null (le responder qui l'a pris),
                  closed_at null, closed_by null, cause text null.
                  monitor_id passe en ON DELETE RESTRICT.

incident_entries  en ajout seul : id bigserial, incident_id, kind, body text null,
                  author_id null (null = Vigie), author_email, author_role,
                  author_external, created_at

audit_events      en ajout seul : id bigserial, organization_id, actor_id, actor_email,
                  action, subject_type, subject_id, details (JSON en texte),
                  reason text null, created_at
```

**Identité de l'auteur figée.** Les entrées et les événements recopient l'email, le rôle et
la marque externe de l'auteur au moment de l'action. Un rôle changé plus tard ne réécrit
pas l'histoire.

**Ajout seul garanti par la base.** Une migration SQL pose un trigger qui refuse
`UPDATE` et `DELETE` sur `incident_entries` et `audit_events`. L'app, de son côté, n'offre
aucune fonction de modification.

**Ce qui ne change pas :** `checks`, `monitor_alerts` et `monitor_certificates` restent liés
au monitor. Comme un monitor n'est plus jamais supprimé, leurs suppressions en cascade ne
se déclenchent plus.

## Rôles et droits

Un seul point de contrôle : une fonction pure `can(role, action)`. Chaque contexte
l'appelle avec l'adhésion active de l'utilisateur.

| Action | admin | responder | observer |
|---|---|---|---|
| Voir les monitors, incidents et salles | oui | oui | oui |
| Voir la liste des membres | oui | oui | oui |
| Inviter, changer un rôle, désactiver un membre | **oui** | non | non |
| Créer, modifier, archiver un monitor | oui | oui | non |
| Recevoir les alertes (incident, certificat) | non | **oui** | non |
| Agir dans une salle : prendre, noter, clore | **jamais** | **oui** | non |
| Voir le journal d'audit | oui | non | oui |

**Règles supplémentaires :**
- Un admin est toujours interne. Un externe est `responder` ou `observer` (auditeur
  externe).
- Une organisation garde au moins un admin actif. On ne peut ni rétrograder ni désactiver
  le dernier.
- Une adhésion désactivée perd l'accès tout de suite. Les droits sont revérifiés :
  - à chaque requête, à chaque événement de page live et à chaque join de channel ;
  - **à chaque mise à jour poussée à une page déjà ouverte** : si l'adhésion n'est plus
    active, la page affiche « Accès retiré » au lieu du contenu ;
  - le channel refuse ensuite tout événement du socket.

  Roost 3.6.0 ne permet pas au serveur de fermer un socket ni de retirer quelqu'un de
  Presence. Un membre désactivé reste donc affiché parmi les présents jusqu'à ce qu'il ferme
  la page. À noter en friction.
- **Réactivation :** un admin peut réactiver une adhésion désactivée. Il choisit le rôle, et
  une raison est obligatoire (événement `member.reactivated`). Une nouvelle invitation pour
  un email dont l'adhésion est désactivée est refusée, avec le message « Réactivez ce
  membre ». La personne garde ainsi une seule identité.

## Règles de traçabilité

- Chaque entrée du fil et chaque événement d'audit portent leur auteur (identité figée) et
  l'heure du serveur.
- Les événements automatiques sont signés « Vigie », avec `author_id` à null : ouverture,
  nouvelle panne, retour, alertes remises.
- **Une alerte n'entre dans le fil qu'une fois remise.**
  - `monitor_alerts` gagne `incident_id`.
  - Quand `deliverPending` remet une alerte, il écrit l'entrée « Mail remis à x » ou
    « Webhook remis » dans la même transaction qui supprime la ligne de la file.
  - Une alerte jamais remise n'apparaît donc jamais comme envoyée.
- **Une raison est obligatoire** pour changer un rôle, désactiver un membre, archiver un
  monitor et clore un incident (la cause). Elle est facultative ailleurs.
- **On n'archive pas un monitor qui a un incident non clos.** Un responder clôt d'abord
  l'incident, avec sa cause, éventuellement sans rétablissement ; ensuite l'admin ou un
  responder archive. C'est la personne qui décide qui signe, et l'admin n'agit jamais dans
  la salle.
- L'événement d'audit s'écrit **dans la même transaction** que le changement : pas de
  changement sans trace, et pas de trace sans changement.
- **Événements d'audit :**
  - `organization.created` ;
  - `member.invited`, `invitation.accepted`, `invitation.revoked` ;
  - `member.role_changed`, avec l'ancien et le nouveau rôle ;
  - `member.deactivated`, `member.reactivated` ;
  - `monitor.created`, `monitor.updated`, avec les champs avant et après ;
  - `monitor.archived`.

## Parcours

**Inscription.**
- Le formulaire d'inscription demande aussi le nom de l'organisation.
- Il crée l'utilisateur, l'organisation et une adhésion `admin`, plus l'événement
  `organization.created`.
- L'admin peut créer des monitors tout de suite.
- Tant que l'organisation n'a aucun responder actif, une bannière prévient l'admin :
  « Personne ne reçoit les alertes ».

**Invitation.**
- L'admin invite un email avec un rôle et la marque externe. Un mail part (visible dans
  Mailpit en local).
- Le lien porte un jeton à usage unique, stocké haché comme les sessions, valable 7 jours.
- L'invitation est liée à l'email invité :
  - un compte existant doit se connecter **avec cet email** pour l'accepter ;
  - sans compte, le lien mène à l'inscription, avec l'email prérempli et verrouillé, et
    sans création d'organisation ;
  - un lien transféré ne sert donc à aucun autre compte.
- L'admin peut révoquer une invitation en attente.

**Organisation courante.**
- Un membre de plusieurs organisations en choisit une, gardée en session. Un sélecteur
  apparaît dans la barre de navigation dès qu'il y en a plus d'une.
- Les pages d'un enregistrement (monitor, incident) vérifient l'adhésion à l'organisation
  **de cet enregistrement**. Un lien reçu par mail marche donc quelle que soit
  l'organisation courante.

**Alerte et salle.**
- Une panne ouvre un incident, ou le rouvre (voir plus bas).
- Les alertes partent vers chaque responder actif de l'organisation, plus le webhook du
  monitor.
- Le mail contient le lien de la salle, `/incidents/:id`.
- La page du monitor liste ses incidents, avec un lien vers chaque salle.

**Cycle d'un incident.**
- **Ouvert :** le monitor est en panne.
- **Rétabli :** le monitor répond de nouveau, `ended_at` est posé.
- **Clos :** un responder le ferme avec sa cause. La salle passe alors en lecture seule.
  - D'ordinaire, on clôt un incident rétabli.
  - Un responder peut aussi clore un incident **non rétabli**, par exemple un site arrêté
    pour de bon. La cause est obligatoire comme toujours, et l'entrée du fil est marquée
    « clos sans rétablissement ».
- **Rechute :** une nouvelle panne **dans l'heure** qui suit le rétablissement, et avant la
  clôture, rouvre le même incident, avec une entrée « de nouveau en panne ». Une série de
  pannes en rafale reste ainsi une seule affaire.
- **Au-delà de cette heure,** une panne ouvre un nouvel incident. L'ancien reste rétabli et
  non clos, en attente de sa cause. Rien ne se clôt tout seul : une clôture est toujours
  signée par un responder.
- **Les alertes** suivent chaque passage *down* ou *up*, comme aujourd'hui, y compris
  pendant une rafale.

## La war room

**La page live `/incidents/:id`** est visible par tout membre actif de l'organisation de
l'incident. Elle contient :
- l'en-tête : monitor, état (ouvert, rétabli, clos), durée, qui l'a pris ;
- le fil : chaque entrée avec son heure, son auteur (email, rôle, « externe ») ou
  « Vigie » ;
- **pour un responder, tant que l'incident n'est pas clos :**
  - « Je prends l'incident » ; si un autre l'avait déjà, l'entrée dit « a repris l'incident
    de X » ;
  - une note, de 2 000 caractères au plus ;
  - « Clore », avec une cause obligatoire. Avant le rétablissement, le bouton devient
    « Clore sans rétablissement » et demande une confirmation ;
- pour un admin ou un observer : le même fil, sans aucun contrôle.

**Le fil en direct.** Chaque écriture (note, prise, clôture, entrée de Vigie) diffuse sur
`incident-feed:<id>`. Chaque page ouverte relit alors le fil.

**Les présents en direct.**
- `authenticateSocket` lit l'utilisateur de la session.
- Le channel `incident:<id>` vérifie l'adhésion active au join, puis appelle
  `Presence.track` avec, comme clé, l'id de l'utilisateur, et comme métadonnées son email,
  son rôle et la marque externe.
- Un hook JS, monté sur un bloc `esw-ignore`, se connecte avec `phoenix.js`, rejoint le
  channel et affiche les avatars : initiales, avec le rôle au survol et en texte.
- Deux onglets d'une même personne ne comptent qu'une fois.

## Reprise des données existantes

Une migration SQL :
- crée une organisation par utilisateur existant, nommée d'après son email ;
- lui donne une adhésion `admin` ;
- rattache ses monitors à cette organisation ;
- puis supprime `monitors.user_id`.

Pour chaque organisation créée, elle écrit un événement `organization.created`, avec
l'utilisateur comme acteur.

Les incidents existants n'ont pas de fil :
- les incidents déjà rétablis sont clos par la migration, signés « Vigie », avec la cause
  « Antérieur à la war room » ;
- un incident encore ouvert le reste, et reçoit une entrée « Ouvert avant la war room ».

Conséquence : les comptes existants deviennent admins et ne reçoivent plus d'alertes tant
qu'ils n'ont pas invité de responder. Ça ne concerne que la base de dev, puisque Vigie
n'est pas déployé.

## Découpage

Partie 1, organisations et droits :
1. Schéma (`organizations`, `memberships`) et reprise des monitors. `MonitorsContext`
   filtré par organisation. Topics live par organisation.
2. La fonction `can(role, action)`, l'adhésion active chargée à chaque requête, et
   l'organisation courante en session.
3. L'inscription qui crée l'organisation.
4. Les invitations : mail, acceptation, inscription par invitation.
5. La page des membres (rôles, désactivation, raison) et les règles du dernier admin et de
   l'admin interne.
6. Le journal d'audit : table, trigger d'ajout seul, page.
7. L'archivage à la place de la suppression, refusé tant qu'un incident n'est pas clos,
   et `RESTRICT` sur `incidents.monitor_id`.
8. Les alertes vers les responders actifs, et la bannière « Personne ne reçoit les
   alertes ».

Partie 2, la war room :

9. `incident_entries` avec son trigger, les entrées de Vigie depuis `UptimeContext`, et la
   règle de rechute.
10. La page live : fil, prise en charge, notes, clôture avec cause (avec ou sans
    rétablissement), liens depuis les mails et la page du monitor.
11. Le channel, Presence et le hook `phoenix.js`.

## Laissé au constructeur

- Les chemins exacts des routes, en dehors de `/incidents/:id`.
- Le format JSON de `details` dans l'audit.
- La version épinglée de `phoenix.js`.
- La présentation des monitors archivés.
- Les messages d'erreur.
- Le choix de l'organisation courante par défaut à la connexion.
- La mise en page, qui revient à Claude pour le balisage et le CSS.

## Choix faits par Claude, à vérifier

- Le nom de l'organisation est demandé à l'inscription.
- L'invitation est liée à l'email invité et valable 7 jours.
- La raison est obligatoire pour les rôles, les désactivations, l'archivage et la clôture.
- Une rechute avant la clôture rouvre l'incident au lieu d'en ouvrir un autre.
- Les alertes ne vont qu'aux responders actifs ; une entrée de Vigie liste qui a été
  alerté.
- Les responders voient la liste des membres, mais pas le journal d'audit.
- Les comptes existants deviennent admins de leur propre organisation.
- L'organisation courante est gardée en session plutôt que dans l'URL.
- L'ajout seul est garanti par des triggers PostgreSQL, en plus de l'app.
- Une rechute rouvre l'incident dans l'heure seulement ; rien ne se clôt tout seul.
- Une alerte entre dans le fil quand elle est remise, pas quand elle est mise en file.
- Une page déjà ouverte affiche « Accès retiré » dès que l'adhésion est désactivée.
- La réactivation est une action d'admin avec raison ; une nouvelle invitation ne réactive
  pas.
- La migration clôt, signés « Vigie », les incidents existants déjà rétablis.
