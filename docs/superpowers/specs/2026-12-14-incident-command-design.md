# Incident command : le nouveau visage de Vigie

Design approuvé le 14 décembre 2026. Il remplace le look « quart de nuit », jamais commité.

## Intention

L'utilisateur trouvait le CSS « trop basique » : Vigie ressemblait à une webapp quelconque,
et « si c'est moche, t'es mort ». Vigie vise PagerDuty, Better Stack et incident.io. Un outil
d'astreinte se juge sur deux questions :
- qui s'occupe de ce qui est cassé ?
- que se passe-t-il si personne ne bouge ?

Le design doit y répondre sur toutes les pages. Son identité doit venir de cette fonction,
pas d'un décor.

## Approches envisagées

Trois agents ont fait chacun une maquette de la liste des moniteurs et de la war room. Un
agent critique les a classées en aveugle, avec le look actuel (maquettes et captures dans
le scratchpad de la session, `design/`) :

1. **Incident command, retenue.** Un bandeau en haut de chaque page montre ce qui est
   cassé et qui s'en occupe. Dans la war room, une console répond à : quoi, depuis quand,
   qui, et l'action suivante. Reproches du critique : bruyante (l'alarme dite quatre fois,
   du rouge partout) et pas finie (textes illisibles, « Take » sous le premier écran sur
   mobile).
2. **Precision tool, écartée.** La plus soignée et la meilleure sur mobile, mais c'est
   Linear sans logo : aucune identité, et l'urgence est trop discrète.
3. **The watch, écartée.** Le cadran est mémorable mais décoratif, et la finition et la
   liste sur mobile sont ratées.
4. **Le look actuel, écarté :** un template d'admin sombre, et la war room ne propose
   aucune action.

## Objectifs

- Le bandeau « Now » en haut de chaque page de l'app connectée : calme quand tout va bien,
  impossible à rater sinon. Chaque incident en cours y a son ticket : son chrono, sa cause,
  et qui l'a. S'il n'a personne, le ticket montre un bouton « Take » et une mèche qui brûle
  jusqu'à l'alerte des admins.
- Une liste des moniteurs groupée par état, avec la colonne « Who has it ».
- Une war room en deux colonnes : le fil à gauche, la console à droite, et « Take » toujours
  visible, collé en bas de l'écran sur mobile.
- La même qualité sur toutes les pages, à 390 px comme à 1440 px.

## Non-objectifs

- Pas de palette ⌘K ni de raccourcis clavier.
- Pas de nouvelle fonction métier : le design montre ce qui existe. Deux exceptions, déjà
  dans les données : l'heure de fin d'une fenêtre de maintenance, et l'heure d'escalade.
- Les incidents rétablis mais pas encore clos n'entrent pas dans le bandeau. Ils restent
  sur la page du moniteur.

## Anti-objectifs : un échec, même si ça marche

- L'alarme dite plusieurs fois sur un écran. Le bandeau la porte ; les pages n'ajoutent ni
  bannière, ni fond rouge sur les lignes, ni compte répété.
- Une couleur qui veut dire deux choses.
- Une page blanche en pleine nuit : l'app suit le réglage du système.

## Ce qui est décidé

### Les règles de couleur

- **Rouge :** une panne, et rien d'autre.
- **Ambre (« fuse yellow ») :** personne n'a l'incident.
- **Vert :** uniquement sur les marques d'état. Les barres up sont un vert éteint (sage).
- **Bleu :** la maintenance.
- **Encre :** ce qui est en direct (le bandeau en alerte, la console de la war room) et le
  bouton principal.
- **Formes :** rond pour up, carré pour down, anneau pour la maintenance, anneau pointillé
  pour « pas encore vérifié ».

### Les thèmes

- **Clair, « papier » :** `#F7F7F4` pour la page, `#FFFFFF` pour les surfaces, `#15171A`
  pour l'encre. Les autres valeurs sont celles des notes de la maquette.
- **Sombre :** la console devient la base de la page, avec les mêmes règles de couleur.
- **L'app** suit `prefers-color-scheme`.
- **Toujours en papier :** la page de statut publique, les abonnements et les post-mortems.
  Ce sont des clients qui les lisent, ou on les imprime.

### Le type

- **Mona Sans,** à axe de largeur : 125 % aux graisses 720–800 pour les titres, les comptes
  et le bandeau ; 100 % à 14–15 px pour l'interface.
- **Martian Mono** à 87,5 % de largeur, en chiffres tabulaires : chronos, heures, URL,
  uptime et latence.
- Les deux viennent de Google Fonts pour l'instant. Il faudra les héberger dans
  `Public/fonts` avant la prod, pour ne pas donner l'IP des lecteurs de la page de statut
  à Google.

### La coque

- **Une barre latérale** remplace la barre du haut, et se replie en barre du haut sous
  1180 px. Elle contient :
  - la marque ;
  - l'organisation et son sélecteur ;
  - la navigation, avec l'état public de la page de statut ;
  - l'utilisateur et la déconnexion.
- **Le bandeau Now** est en haut, au-dessus de tout.

### Le bandeau Now, et comment il reste en direct

Roost ne met à jour en direct que le contenu d'une page live, jamais la mise en page
commune. Phoenix le fait avec une LiveView `sticky` dans le layout. C'est la friction n° 78.

- **Le rendu :** le bandeau est rendu par le layout, à partir de données qu'un plug charge,
  donc il existe sur toutes les pages, live ou non.
- **Les mises à jour :** un flux SSE, `GET /rail/stream`, s'abonne au topic
  `rail:<organisation>` du PubSub. À chaque message, il relit les incidents et renvoie le
  HTML du bandeau. Il l'envoie aussi à la connexion, pour rattraper ce qui a changé entre
  le rendu de la page et l'ouverture du flux.
- **Qui prévient :** un seul appel, `NowRail.changed(organisation)`. Il part quand un
  incident s'ouvre ou se rétablit, quand on le prend, quand Vigie l'escalade, quand on le
  clôt, et quand on archive un moniteur.
- **Le navigateur :**
  - un `EventSource` par onglet remplace le contenu du bandeau ;
  - les chronos et la mèche avancent chaque seconde côté client ;
  - l'onglet caché ferme son flux et le rouvre en revenant, ce qui libère des connexions
    en HTTP/1.1.
- **« Take » dans le bandeau :** un formulaire POST vers `/incidents/:id/take`, qui prend
  l'incident et ouvre sa war room. Le bouton n'apparaît que pour un rôle qui peut prendre.
- **Écartées :**
  - mettre le bandeau dans chaque page live : chaque page n'écoute qu'un type de message,
    et il aurait fallu les unifier dans cinq pages, avec une version figée pour les pages
    non live ;
  - passer par un canal : un job ne peut pas diffuser sur un canal sans connexion.

### Le contenu du bandeau

- **Calme :** une ligne papier, « All up », avec le nombre de moniteurs, et celui des
  moniteurs en maintenance s'il y en a.
- **En alerte :**
  - un bloc rouge compte les pannes ; l'ambre compte les incidents que personne n'a ;
  - puis vient un ticket par incident en cours, d'abord ceux que personne n'a (l'escalade
    la plus proche en premier), puis les autres par ancienneté ;
  - ce qui ne tient pas en largeur devient un ticket « N more down » vers la liste.
- **Dans la war room,** le ticket de l'incident ouvert est soudé à la page.
- **Sur mobile,** le bandeau tient en une ligne de résumé plus une rangée de tickets
  compacts qui défile, en moins de 110 px de haut.

## Découpage

Chaque lot est validé dans le scratch, copié dans le repo, compilé, testé, puis commité
après validation de l'utilisateur.

1. **Fondations et coque :**
   - les tokens clairs et sombres, et les polices ;
   - la barre latérale ;
   - tous les composants existants (boutons, cartes, tableaux, marques d'état, formulaires,
     modales) restylés, pour que chaque page actuelle tienne.
2. **Le bandeau Now :**
   - les données, la vue, le plug, le flux SSE et `NowRail.changed` ;
   - « Take » en POST, les chronos et la mèche ;
   - le retrait de la bannière « N are down » de la liste.
3. **La liste des moniteurs :**
   - les groupes par état avec leurs comptes, le décompte et la carte de la flotte ;
   - la colonne « Who has it », et la latence dans les barres ;
   - les up repliés en « N more up » tant que quelque chose est down, puis paginés ;
   - la ligne mobile de Precision tool.
4. **La war room :**
   - la console (chrono, faits, propriétaire, mèche, Take, fermeture) ;
   - un repère par type d'entrée dans le fil ;
   - la ligne « Now » suivie de l'escalade prévue ;
   - les étapes en boutons segmentés, et « Take » collé en bas sur mobile.
5. **Le reste :** la page d'un moniteur, l'organisation, l'audit, les rapports, la page de
   statut, la connexion et le post-mortem. Puis une revue en aveugle par un agent critique,
   sur les captures de toutes les pages.

## Laissé au constructeur

- Les tailles exactes, tant que les règles de couleur et de répétition tiennent.
- Le nombre de tickets visibles avant « N more down », selon la largeur.

## Choix faits par Claude, à vérifier

- **Le bandeau passe par SSE et non par un canal.** Avec plusieurs onglets en HTTP/1.1 (le
  serveur de dev), on peut toucher la limite de six connexions. Fermer le flux des onglets
  cachés limite le problème.
- **« Take » dans le bandeau ouvre la war room** au lieu de rester sur la page.
- **Le post-mortem garde le bandeau à l'écran,** mais l'impression le masque.
- **« Take » dans le bandeau ne prend qu'un incident que personne n'a.** Si un autre
  responder l'a pris entre-temps, il le garde, et la war room dit qui a été le premier.
  La war room, elle, permet toujours de reprendre un incident à quelqu'un.
- **Le bandeau affiche « Live » et l'heure UTC,** et passe à « Reconnecting… » quand le
  flux tombe.
