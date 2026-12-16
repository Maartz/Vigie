# Frictions rencontrées en construisant Vigie

Journal tenu pendant la construction, pour le récap final. Versions : roost-cli 3.0.1,
Swift 6.4, macOS. Côté framework, l'étape 1 a compilé contre le checkout local de
swift-roost (`main`, après 2.5.0), mais les étapes 2 à 5 ont tourné, sans qu'on le
sache, sur la 2.5.0 publiée (voir le point 7). Les points 1 à 4 valent donc pour la 2.5.0.

Chaque entrée dit ce qui a été vu, ce qui était attendu, et d'où ça vient dans le code.

# Récap : quoi corriger, par dépôt

Vigie couvre l'auth, une page live générée, des jobs PostgreSQL avec cron, des
broadcasts vers les pages live, le mail SMTP, un test avec base de données, et
`@Resource` avec un `ResourceContext` scopé. Tout marche, mais il a fallu deux
contournements dans l'app (un PubSub global, un mailer passé en paramètre), une
réécriture à la main de la page générée et un `index()` factice pour `@Resource`.

Le 10 décembre, ce récap a été envoyé aux sessions qui travaillent sur swift-roost
(avec les points de roost-cli, qui n'a pas de session), Spectro, ESW et Nexus.

**roost-cli 3.3.0, publiée le 10 décembre au soir.** Elle génère les apps sur Roost 3.1.0
et corrige :
- #24 : un build qui plante n'affiche que ses erreurs ;
- #2 : les logs du serveur sont colorés ;
- #15 : `:cascade` ;
- #7 : `roost server` affiche la version du framework utilisée ;
- #3 et #26 : les messages de `gen auth` et de `gen dockerfile` ;
- et `roost server` ne lance plus de conteneur Postgres quand l'app lit `DATABASE_URL`.

Pour #27, le message d'erreur qui conseille `sslmode=require` est écrit, mais il attend
le feu vert pour partir dans une 3.1.1.

**swift-roost 3.2.0 et roost-cli 3.4.0, publiées le 10 décembre dans la nuit**, avec le
feu vert de l'utilisateur donné à la session swift-roost. Rien à changer dans Vigie
pour passer de 3.1.0 à 3.2.0.
- **swift-roost 3.2.0 :**
  - #27 : quand PostgreSQL refuse une connexion en clair, l'erreur dit d'ajouter
    `?sslmode=require` à `DATABASE_URL` ou de passer `tls: .require`. Le défaut ne
    change pas : sans `sslmode`, pas de chiffrement ;
  - #9 : `ROOST_SMTP_URL=smtp://localhost:1025?tls=none` envoie par un relais sans TLS
    comme Mailpit, donc Vigie n'a plus besoin de surcharger `mailer` en dev.
- **roost-cli 3.4.0** (`mint install roost-framework/roost-cli@3.4.0`) :
  - #28 : `roost gen` seul propose les générateurs dans une liste filtrable.
    `resource`, `live`, `html`, `json`, `schema` et `context` posent leurs questions
    avec un en-tête d'étapes, les champs dans un tableau, une étape de revue pour
    ajouter, changer ou retirer un champ, et un aperçu des fichiers, des routes et du
    SQL de la migration avant de générer. `gen migration` demande son nom ;
  - #5 : `roost gen live` route la page avec `live(...)` et écrit un contrôleur
    `@Resource(except: [.index])`. La page générée ne déclare pas encore de sujets : le
    câblage des broadcasts reste à la main.
- **Encore ouverts côté swift-roost :** le câblage des broadcasts dans `gen live`, #12,
  #14 (attend une version majeure), #17, #1, #21, #23, l'alias `HTTPError` et l'idée
  `event.unused`.

**Roost 3.1.0, publiée le 10 décembre au soir.** Vigie est passée dessus :
- #19 : `DATABASE_URL` et TLS, ce qui débloque Fly ;
- #6 : les jobs passent par `context.repo()` et `context.mailer` ;
- #13 : `@Resource(except: [.index])`. Le faux `index()` qui répondait 404 a disparu,
  et `resources` n'a plus besoin de `except:` ;
- #10 et #11 : les tests utilisent `withTestDatabase(Vigie.self)` de RoostTest, et le
  helper maison de Vigie a disparu ;
- #25 : le test de bout en bout tourne dans le sandbox de Spectro avec
  `TestApp(Vigie.self, repository: repo)`. Le vrai job cron y voit les lignes du test,
  et son mail d'alerte arrive dans `app.mailbox`. Il n'y a plus ni nettoyage manuel ni
  e-mails uniques, et `vigie_test` reste vide après le run ;
- les 8 tests passent.

**Suivi, fin du 10 décembre** (session swift-roost). Tout est commité en local, rien
n'est poussé : la publication attend le feu vert de l'utilisateur. swift-roost 3.0.0 et
roost-cli 3.2.0 sont sortis.
- **roost-cli `main`**, six commits après 3.2.0, `check_local.py` vert :
  - #24 : une erreur de build s'affiche comme les erreurs elles-mêmes, avec extraits ;
    `--verbose` donne toute la sortie de SwiftPM ;
  - #2 : les logs du serveur sont colorés ;
  - #15 : `monitor:reference:cascade` ;
  - #16 : `name:type:optional` est documenté ;
  - #3 : `roost db setup` est mentionné ;
  - #7 : `roost server` affiche le framework utilisé.
- **swift-roost `main`**, trois commits après 3.0.0 :
  - #19 : `DATABASE_URL`, et TLS par `sslmode` ;
  - #6 : `JobContext` porte `pubSub` et `mailer`, et le mail d'un job arrive dans
    `app.mailbox` ;
  - #10 et #11 : `withTestDatabase(App.self)`, qui ouvre toujours la base `_test`.
- **Écrit, pas encore sur `main` :** #13, sous la forme `@Resource(except: [.index])`.
- **Encore ouverts :** #5, #12, #9, #14 (la correction change le protocole `RoostApp`,
  c'est à l'utilisateur de trancher), #17, #1, #21, #23, l'alias `HTTPError`,
  `event.unused` dans `FormValues`, la moitié de #25 (les jobs d'un `TestApp` qui reçoit
  un repository n'ont pas de base) et #26.
- **Vigie est passée sur Roost 3.0.0** (ESW 1.11.0, Spectro 4.1.0, Nexus 2.1.0) :
  - `.redirectAfterLogin()` et `signedInPath = "/monitors"` remplacent les redirections
    en dur ;
  - les tests attendent `SpectroError` ;
  - les 8 tests passent.

**Suivi, au 10 décembre :**
- **#22, fait pour la 3.0** (swift-roost d76c161, roost-cli 17c647b, en local, ni
  poussé ni tagué) :
  - `loginUser` renvoie une `Connection` ;
  - `redirectAfterLogin()` lit `auth_return_to` une seule fois et ignore tout ce qui
    n'est pas un chemin local, sinon il redirige vers `RoostApp.signedInPath` ;
  - `requireAuth` n'enregistre la page que pour un GET, et `gen auth` génère la ligne.
- **#18, partie erreurs, fait pour la 3.0** (swift-roost d544d85) :
  - `ScopedRepo` lève `SpectroError.notFound` ;
  - le rescue d'erreurs et les événements live le changent en 404. Ça règle aussi
    `getOrFail` et `firstOrFail`, qui renvoyaient bien un 500 avant.

  À la migration, les tests de Vigie qui attendent `NexusHTTPError` d'un context
  devront attendre `SpectroError`.
- **#20, fait dans ESW `main`** (5422b9b, 0c509a7, poussés, sortie prévue en 1.11.0).
  Mesuré sur Vigie avec de vraies modifications : environ −0,1 s, négligeable à cette
  taille. Le gain apparaît sur une cible plus grosse : −2 s sur 40 templates d'après
  ESW. Le correctif :
  - seuls les fichiers modifiés sont réanalysés ;
  - un fichier généré identique n'est plus réécrit ;
  - un fichier est généré par template.
- **Prévu après la 3.0.0, sans changement cassant :** l'alias `HTTPError`,
  `ResourceContext` construit à partir d'un scope, #23, #19, et les autres points de
  swift-roost.
- **Notés par Spectro sans être commencés :** #17, et `DatabaseConfiguration(url:)`
  pour #19.
- **#4, côté ESW :**
  - l'utilisateur garde le debounce par défaut à 150 ms ;
  - ESW `main` (ed415c1, pas encore de version) ajoute l'équivalent de `used_input?` :
    `event.unused` et `event.isUsed("url")` dans un `esw-change`. Un submit marque tous
    les champs comme utilisés ;
  - Roost 2.6 transmet l'événement tel quel (`JSONDecoder` dans `LiveRoute.swift`), donc
    la liste arrive sans changer Roost.

  Reste à faire : dans Vigie, filtrer les erreurs sur `isUsed` dans
  `MonitorsLive.handleEvent` une fois la version publiée. Dans Roost, `FormValues` ou
  `<.input>` pourraient filtrer tout seuls, et `gen live` l'émettre.
- **#24 et #2, pris par la session swift-roost** pour la release de roost-cli qui suivra
  la 3.2.0. Les arbres de roost-cli et de swift-roost restent gelés tant que spectro-2e
  coupe les releases 3.0.0 et 3.2.0. Ce qui est prévu :
  - `swift build` est lu par un pipe ;
  - les erreurs passent en premier, avec leur extrait de code ;
  - le bruit de SwiftPM n'apparaît qu'avec `--verbose` ;
  - les logs du serveur sont colorés par niveau et par statut ;
  - le serveur tourne sous un pseudo-terminal : avec un pipe, les `print` de l'app
    arrivent en retard, à cause du buffer ;
  - pas de `LogHandler` coloré dans le framework : `LoggingSystem.bootstrap` ne peut être
    appelé qu'une fois par processus, et ferait planter une app qui installe le sien.

Ordre suggéré, de ce qui coûte le plus cher à l'utilisateur au plus cosmétique :

**roost-cli**
1. **(7) Dire quel framework l'app utilise.** C'est ce qui a coûté le plus de temps :
   trois étapes sur la 2.5.0 sans le savoir, puis une erreur de compilation absurde (8).
2. **(5) `gen live` doit générer `live()`** à la prochaine release du framework. Sinon la
   page générée ne reçoit aucun broadcast.
3. **(15) `ON DELETE` pour les références de `gen schema`.** Sans lui, la première
   suppression d'un parent qui a des enfants échoue.
4. **(16) Une syntaxe de champ optionnel sans `?`**, ou `:optional` documenté. Le
   README et l'assistant de la 3.1.0 couvrent déjà le cas, en partie.
5. **(4) Émettre `esw-debounce`** dans le formulaire généré par `gen live`.
6. **(3) `gen auth` doit conseiller `roost db setup`**, pas `roost migrate`. Une ligne.
7. **(24, 2, 1) Faire passer par Noora toute la sortie du CLI :** l'utilisateur l'a
   demandé deux fois, donc à remonter dans la liste. Concrètement :
   - les erreurs de build, filtrées et mises en forme (`roost build`, `roost server`) ;
   - les logs du serveur, colorés par niveau et par statut HTTP ;
   - les lignes `[roost]` ;
   - `roost routes` en tableau, ce qui demande au framework une sortie lisible par le
     CLI, par exemple `routes --json`.
8. **(21) Cache de build dans le Dockerfile généré** (`--mount=type=cache` sur
   `.build`), pour que chaque déploiement ne recompile pas toutes les dépendances.

**swift-roost**
1. **(6) `pubSub` et `mailer` dans `JobContext`.** Supprime les deux contournements de
   Vigie et rend le mail d'un job visible dans `app.mailbox`.
2. **(10) Un `withTestDatabase` dans RoostTest**, pour ne plus avoir quinze lignes de
   mise en place par test. Celui de Vigie (`TestSupport.swift`) peut servir de base.
3. **(11) `ROOST_ENV=test` :** le passer par défaut sous `swift test`, ou au moins le
   mettre dans la commande du README. Le `withTestDatabase` ci-dessus règle le cas.
4. **(12) `handleEvent(_:state:conn:)` optionnel dans `LivePage`**, et un aiguillage
   qu'une page ne peut pas écraser par erreur. Le piège coupe les broadcasts sans
   aucune erreur.
5. **(18) Sortir HTTP du domaine** (`@Resource` est sorti en 2.6.0) : `ScopedRepo` lève une
   erreur de domaine (via `HTTPErrorConvertible`), `ResourceContext` part d'un scope
   et pas d'une `Connection`, et un alias `HTTPError`.
6. **(13) `@Resource` sans `index` :** `@Resource(except: [.index])` ou une convention
   qui accepte une vue live. Sinon toute app générée avec `gen live` écrit un stub.
7. **(9) Relais SMTP local configurable par URL**, ou `Mailer.environmentDelivery` public.
8. **(14) Supprimer les warnings d'isolation de `TestBrowser`** sous Swift 6.4.
9. **(2) Logs colorés** en dev : un `LogHandler` qui colore par niveau.
10. **(19) `DATABASE_URL` et TLS pour la base**, à placer haut dans la liste : sans eux,
    une app Roost ne peut pas utiliser une base Postgres hébergée hors du réseau privé.
11. **(22) Retour après connexion :** `RoostApp.signedInPath` et
    `conn.loginUser(...).redirectAfterLogin()`, qui lit `auth_return_to`. `requireAuth`
    limité aux GET, et `gen auth` qui génère cette ligne. Visé pour la 3.0, parce que
    `loginUser` ne renverrait plus de tuple.
12. **(23) Routes typées**, l'équivalent Swift de `~p`. C'est un gros chantier, à prévoir
    pour la 3.0.

**Spectro**
1. **(17) `Query.deleteAll()`** qui renvoie le nombre de lignes, et réexporter
   `PostgresData` depuis Roost pour le SQL brut paramétré.

**ESW**
1. **(20) Plugin de build incrémental :** n'écrire `ESWTemplates.swift` que si son contenu
   change, puis générer un fichier par template.
2. **(4) Debounce de `esw-change` plus long par défaut** (150 ms actuellement), et
   erreurs affichées seulement sur les champs déjà touchés. Ce second point vient de la
   lecture du code, il n'a pas été vu dans le navigateur.

## 1. `roost routes` : sortie brute, sans mise en forme

- **Vu :** les lignes de build SwiftPM (`Building for debugging...`, `Build complete!`),
  puis la liste des routes en texte nu.
- **Attendu :** le rendu Noora que le CLI utilise ailleurs (tableau, couleurs), sans le
  bruit du build.
- **Origine :** `roost routes` lance l'exécutable de l'app (`runApp(["routes"])`,
  `roost-cli/Sources/RoostCLI/Commands/Routes.swift`), et c'est le framework qui
  imprime : `print(app.roost_routeTable)` dans `swift-roost/Sources/Roost/RoostApp.swift`.
  Noora n'existe que dans roost-cli, donc le CLI n'a aucune prise sur ce texte.

## 2. `roost server` : aucune couleur dans les logs

- **Vu :** les lignes `[roost] ...` et les logs de l'app (`... info Hummingbird: ...`)
  sortent toutes de la même couleur.
- **Attendu :** des logs colorés par niveau et par source. Sans ça, la sortie du serveur
  de développement perd son intérêt.
- **Origine, deux sources distinctes :**
  - les lignes `[roost]` sont des `print` simples dans
    `roost-cli/Sources/RoostCLI/Commands/Build.swift`, alors que `roost build`, dans le
    même fichier, passe par Noora ;
  - les logs de l'app viennent du handler par défaut de swift-log : Roost n'appelle pas
    `LoggingSystem.bootstrap`, donc rien ne les colore.
- **Relance de l'utilisateur (10 décembre) :** « les logs de serveur qui sont de la même
  couleur aussi. On a Noora, donc on peut faire mieux ! »
- **Piste côté roost-cli :** `ProcessManager.startServer` branche la sortie du serveur
  directement sur le terminal (`standardOutput = FileHandle.standardOutput`). En la
  faisant passer par un `Pipe`, `roost server` pourrait reformater chaque ligne :
  - colorer le niveau du format swift-log (`… info Hummingbird: …`) : gris pour
    trace/debug, rouge pour error, et ainsi de suite ;
  - colorer le statut HTTP des lignes du request logger (2xx vert, 4xx jaune, 5xx rouge),
    comme le `Sent 200 in 3ms` de Phoenix ;
  - faire passer les lignes `[roost]` par Noora.

  Côté framework, un `LogHandler` coloré en dev (`LoggingSystem.bootstrap`) servirait
  aussi aux apps lancées sans le CLI.

## 3. `roost gen auth` conseille `roost migrate`, la doc dit `roost db setup`

Relevé par Claude en lisant le générateur, pas par l'utilisateur.

- **Vu :** le message final dit « Run 'roost migrate' then visit /auth/register »
  (`roost-cli/Sources/RoostCLI/Commands/GenAuth.swift`).
- **Attendu :** la même commande que le Quickstart, `roost db setup`, qui crée la base
  avant de migrer. Sur une app neuve la base n'existe pas encore.
- **Non vérifié :** ce que fait `roost migrate` quand la base manque.

## 4. Formulaire live : la validation saute pendant la frappe

- **Statut : publié dans ESW 1.12.0**, que Vigie utilise depuis le 11 décembre :
  `LiveEvent.unused` et `event.isUsed(_:)` permettent de n'afficher que les erreurs des
  champs touchés. `MonitorsLive` ne s'en sert pas encore.

- **Vu :** gros jitter sur le formulaire de création de `/monitors` (généré par
  `roost gen live`). La validation part à presque chaque touche.
- **Attendu :** un debounce qui attend une pause dans la frappe.
- **Origine :**
  - ESW Live débounce déjà `esw-change`, mais à 150 ms par défaut
    (`ESWLive/Resources/esw-live.js`, méthode `input`). C'est plus court que l'écart
    entre deux touches d'une frappe normale, donc chaque touche fait un aller-retour.
    `esw-debounce="300"` règle ce délai (0 à 5 000 ms) ;
  - le gabarit généré (`Views/monitors/index.live.hesw`) pose `esw-change` sans
    `esw-debounce`.
- **Lu dans le code par Claude, pas observé dans le navigateur :** l'événement
  `validate` valide tout le formulaire (`CreateMonitorInput.validated()` exige `name`
  et `url`). Taper dans Name affiche donc une erreur sous Url, encore vide, ce qui
  déplace la mise en page. Phoenix n'affiche les erreurs que des champs déjà touchés.
- **Pistes :** défaut plus long dans ESW Live, `esw-debounce` émis par le générateur,
  erreurs limitées aux champs touchés.

## 5. `roost gen live` écrit une page qui ne reçoit pas les broadcasts

- **Statut : publié dans roost-cli 3.4.0** pour le routage (`live(...)` et
  `@Resource(except: [.index])`). La page générée ne déclare pas encore de sujets.

Relevé par Claude en préparant l'étape 6 ; l'utilisateur doit réécrire le routage à la main.

- **Vu :** le générateur crée un `LiveRoute` à la main (`static let route` dans
  `Live/MonitorsLive.swift`), ajouté aux `services` et aux routes de `App.swift`, et
  rendu par `MonitorController.index`.
- **Attendu :** la forme de `main`, `live("/monitors", MonitorsLive())`. La doc
  (`LivePages.md`) le dit : « A LiveRoute created by hand doesn't receive these
  broadcasts ». La page générée ne peut donc pas être mise à jour depuis un context ou
  un job, ce qui est le principal intérêt d'une page live.
- **Origine :** roost-cli 3.0.1 génère pour swift-roost 2.5.0, qui n'a pas `live()`.
  À corriger dans roost-cli avec la prochaine release du framework.

## 6. Un job n'a pas accès au PubSub de l'app

Relevé par Claude en préparant l'étape 6.

- **Vu :** `JobContext` porte `spectro`, `queue` et `userInfo`, et rien d'autre.
  `PostgresJobQueue` le crée avec `spectro` et `queue` seulement
  (`Jobs/PostgresJobQueue.swift`). Quand `RoostApp.pubSub` vaut `nil`, l'app crée un
  `InMemoryPubSub` interne (`RequestPipeline.swift`) qu'aucun job ne peut atteindre.
- **Attendu :** pouvoir prévenir les pages live depuis un job, comme
  `Phoenix.PubSub.broadcast(MyApp.PubSub, ...)` en Phoenix.
- **Contournement dans Vigie :** un `PubSub.inMemory()` global, renvoyé par
  `RoostApp.pubSub` et utilisé directement par le job.
- **Piste :** ajouter `pubSub` (et `mailer`) à `JobContext`. Pour le mail, il y a déjà
  le global `Mailer.delivery`.
- **Conséquence en test :** un mail envoyé par un job passe par `Mailer.delivery`, pas
  par `app.mailbox` de `TestApp` (`SendingEmail.md` le dit). Pour le vérifier, Vigie
  passe le mailer en paramètre à la logique du job.

## 7. L'app repasse sans prévenir sur le framework publié

- **Vu :** à l'étape 6, la compilation échoue sur `live(...)`. L'app compilait contre
  swift-roost 2.5.0 publiée depuis l'étape 2 (`.build/workspace-state.json` daté de
  18:16), alors que l'étape 1 utilisait le checkout. `live()` n'existe que sur `main`.
- **Attendu :** savoir quel framework on utilise, ou au moins une alerte quand on change.
- **Origine :** le `Package.swift` généré lit `ROOST_FRAMEWORK_PATH` à chaque
  résolution. Un terminal sans l'`export` retombe sur la release, et rien ne s'affiche :
  ni `roost server`, ni le build, ni `roost routes`.
- **Pistes :** afficher au démarrage de `roost server` la source du framework (version
  publiée ou chemin du checkout). roost-cli sait déjà la lire
  (`ProjectDiscovery.resolvedFrameworkVersion`). Ou proposer `roost new --framework <path>`,
  qui écrit le chemin dans `Package.swift`.

## 8. Une fonction absente donne une erreur de compilation trompeuse

- **Vu :** avec la 2.5.0, `live("/monitors", MonitorsLive(), title: "Monitors")` dans
  `routes` donne « no exact matches in call to static method 'buildExpression' …
  candidate expects value of type 'Route' (got 'ESWLiveRender') ». On croit à une
  faute de frappe.
- **Origine :** sans le `live()` de Roost, le seul `live` visible est la macro d'ESW
  `#live(_:) -> ESWLiveRender` (`ESW/Macros.swift`), et le compilateur s'en sert pour
  son message.
- **Piste :** difficile à corriger côté Roost. Le point 7 rend ce cas rare.

## 9. Mailpit en dev oblige à figer le mailer dans le code

- **Statut : publié dans swift-roost 3.2.0** : `ROOST_SMTP_URL=smtp://localhost:1025?tls=none`.
  Appliqué dans Vigie le 11 décembre : la surcharge de `mailer` est retirée, et l'URL
  de dev vit dans `mise.toml` (voir #34).

Relevé par Claude en préparant l'étape 7.

- **Vu :** `ROOST_SMTP_URL` n'accepte que `smtps://` et `smtp://`, et `smtp://` exige
  STARTTLS. Mailpit n'a pas de TLS, donc la doc (`SendingEmail.md`) fait déclarer
  `SMTPDelivery(..., security: .none)` dans `RoostApp.mailer`. Une fois `mailer`
  surchargé, l'app perd le comportement par défaut, parce que
  `Mailer.environmentDelivery` est `internal` (`Mailer.swift`). On ne peut donc pas
  écrire « Mailpit en dev, `ROOST_SMTP_URL` ailleurs » sans recopier ce code.
- **Attendu :** configurer le relais local par l'environnement, comme les autres, par
  exemple avec `smtp://127.0.0.1:1025?tls=none`. Phoenix, lui, fournit une boîte aux
  lettres de dev intégrée (Swoosh, `/dev/mailbox`).
- **Pistes :** accepter une URL sans TLS limitée à localhost, ou rendre public
  `Mailer.environmentDelivery`.
- **Conséquence au déploiement (étape 17) :** pour garder Mailpit en dev et
  `ROOST_SMTP_URL` en prod, Vigie recopie le défaut à la main
  (`try SMTPDelivery(url:)`, sinon `LoggerDelivery`). Il perd en route l'avertissement
  au démarrage (`ProductionLoggerDelivery`) et l'arrêt propre sur une URL invalide.

## 10. Un test avec base de données demande une quinzaine de lignes de mise en place

Relevé par Claude en préparant l'étape 8.

- **Vu :** pour obtenir un repository de test, l'exemple du framework
  (`examples/Roost/Tests/.../ReadingWorkflowTests.swift`) recrée un `SpectroClient` à la
  main à partir de `Database.postgres(...)`, l'enveloppe dans `withTestRollback`, puis
  le ferme dans un `do/catch` pour couvrir aussi le cas d'échec. On répète ça dans chaque
  test.
- **Attendu :** l'équivalent de `use MyApp.DataCase` en Phoenix : un repo en sandbox en
  une ligne.
- **Piste :** dans RoostTest, `withTestDatabase(Vigie.self) { repo in ... }`, qui lit la
  configuration de l'app, ouvre le client, annule la transaction et ferme le client.
- **Contournement dans Vigie :** `Tests/VigieTests/TestSupport.swift` définit ce
  `withTestDatabase` en 15 lignes, plus `makeUser` et `makeMonitor`. Chaque test
  tient maintenant en une dizaine de lignes. C'est le code à reprendre dans RoostTest.

## 11. `swift test` vise la base de dev si on oublie `ROOST_ENV=test`

Relevé par Claude dans le code (`Database.swift`, `AGENTS.md`), pas encore vérifié à
l'exécution.

- **Vu :** `Roost.env` vaut `.dev` par défaut, y compris pendant `swift test`, donc
  `Database.postgres(database: "vigie")` ouvre `vigie_dev`. Le README dit de préparer la
  base de test avec `ROOST_ENV=test roost db setup`, puis de lancer
  `DB_HOST=… DB_PORT=… swift test` sans `ROOST_ENV=test`. Ce test-là touche la base de
  dev.
- **Piste :** passer à `.test` par défaut sous `swift test`, ou ajouter `ROOST_ENV=test`
  à la commande du README.
- **Contournement dans Vigie :** le helper `withTestDatabase` lit la config de l'app sous
  `Roost.$environmentOverride.withValue(.test)`, comme le fait déjà `TestApp`. Depuis,
  `DB_HOST=… DB_PORT=… swift test` vise `vigie_test` sans `ROOST_ENV=test`.

## 14. `swift test` affiche des warnings de RoostTest

- **Vu :** sous Swift 6.4, chaque build de test affiche des warnings venant du framework,
  pas de l'app : « conformance of 'App' to protocol 'RoostApp' may be isolated »
  (`RoostTest/TestBrowser.swift:7` et `:61`, entre autres).
- **Attendu :** une sortie de test propre. Ces warnings noient ceux de l'app.
- **Origine :** `TestBrowser<App: RoostApp>` passe `App` à un acteur et à un contexte
  `@concurrent` sans que la conformité soit déclarée non isolée.

## 12. `LivePage` : deux `handleEvent` faciles à confondre, dont un piège

- **Vu :** pour la page publique en lecture seule, on a écrit
  `handleEvent(_:state:)`, sans `conn`. Le compilateur réclame
  `handleEvent(_:state:conn:)`, que `LivePage` exige même pour une page qui ne reçoit
  aucun événement du navigateur.
- **Le piège, lu dans le code par Claude et non déclenché :** `handleEvent(_:state:)`
  est la signature d'`Interactive` (ESW). L'extension de `LivePage` l'implémente pour
  aiguiller vers `handleEvent(_:state:conn:)`, et vers `handleInfo` pour les broadcasts
  (`Live/LivePage.swift`). Une page qui définit aussi `handleEvent(_:state:)` remplace cet
  aiguillage : elle compile, mais ne reçoit plus aucun broadcast, sans erreur.
- **Pistes (point 12) :** une implémentation par défaut de `handleEvent(_:state:conn:)` qui lève
  `LiveError.invalidEvent` (en Phoenix, `handle_event` est optionnel), et un nom
  distinct pour l'aiguillage, ou une erreur de compilation quand une page le redéfinit.

## 13. `@Resource` exige une action `index`, même quand la liste est une page live

Relevé par Claude dans le code (`ResourceController.swift`, macro `ResourceMacro`), en
préparant l'étape 11.

- **Vu :** la macro écrit toujours la convention `index`, qui rend
  `MonitorsIndexView(monitors:)`, une vue de type `String`. Avec `gen live`, la liste
  est une page live (`MonitorsLiveView`, rendue en `ESWLiveRender`), et
  `resources(..., except: [.index])` ne route jamais cette action. Il faut quand même
  une vue `MonitorsIndexView` ou une méthode `index()` à soi, sinon rien ne compile.
- **Comment l'exemple s'en sort :** il garde un `BookmarksIndexView` de type `String`
  qui enveloppe la vue live, avec le commentaire « remains available for ordinary
  rendering and tests ». Vigie déclare plutôt un `index()` qui répond 404.
- **Pistes :** ne pas écrire la convention quand la vue n'existe pas (ce que la macro ne
  peut pas savoir), un `@Resource(except: [.index])`, ou une convention `index` qui
  accepte une vue live.

## 15. `gen schema` : une référence sans `ON DELETE`

Relevé par Claude dans le générateur, en préparant l'étape 13 (historique des checks).

- **Vu :** `roost gen schema Check monitor:reference …` écrit
  `"monitor_id" UUID NOT NULL REFERENCES "monitors"("id")`, sans `ON DELETE`
  (`roost-cli/Sources/RoostCLI/Utils/FieldParser.swift`, `sqlDefinition`). Dès qu'un
  moniteur a un check, le supprimer échoue sur la contrainte, et le bouton Delete de la
  page live casse. `gen auth`, lui, écrit `ON DELETE CASCADE` pour `user_tokens`.
- **Attendu :** une option, comme en Phoenix (`references(:monitors, on_delete:
  :delete_all)`), par exemple `monitor:reference:cascade`. Ou au moins un commentaire
  dans la migration générée.
- **Contournement :** ajouter `ON DELETE CASCADE` à la main dans la migration.
- **Toujours ouvert sur `main`** (3.1.0 en préparation) : le nouvel assistant de
  `gen schema` demande vers quel modèle pointe une référence, pas ce qui arrive à la
  suppression.

## 16. `gen schema … latency_ms:int?` : zsh refuse la commande

- **Vu :** `roost gen schema Check monitor:reference status:string latency_ms:int?`
  donne `zsh: no matches found: latency_ms:int?`. Le CLI ne se lance même pas.
- **Origine :** `?` est un joker de zsh, le shell par défaut de macOS. Sans fichier
  correspondant, zsh arrête la commande (option `nomatch`). La syntaxe des champs
  optionnels (`FieldParser.swift`) heurte donc le shell de presque tous les utilisateurs
  Mac. La forme `latency_ms:int:optional` passe sans guillemets, mais elle n'est
  documentée que comme « legacy » dans un commentaire du code.
- **Contournement :** `'latency_ms:int?'` entre guillemets.
- **Déjà traité en partie dans roost-cli 3.1.0** : le README
  dit de mettre les guillemets sous zsh, et `roost gen schema` lancé sans arguments pose
  les questions une par une, ce qui évite le problème. Reste à décider si `:optional` ou
  une autre syntaxe sans joker doit devenir la forme documentée.

## 17. Spectro ne sait pas supprimer par requête

Relevé par Claude dans Spectro 2.6.0, en préparant l'étape 15 (purge des checks).

- **Vu :** `Query` sait lire, compter et agréger, mais pas supprimer. `Repo.delete`
  prend un seul identifiant. Pour purger les checks de plus de 7 jours, il faut du SQL
  brut (`repo.executeRawSQL`).
- **Aggravant :** `executeRawQuery(sql:parameters:)` prend des `[PostgresData]`, mais
  Roost ne réexporte pas PostgresNIO (`Exports.swift`). Une app ne peut donc pas passer
  de date en paramètre sans ajouter PostgresNIO à ses dépendances. Vigie écrit la durée
  dans le SQL (`NOW() - INTERVAL '7 days'`).
- **Attendu :** `repo.query(Check.self).where { $0.createdAt < cutoff }.deleteAll()`, comme
  `Repo.delete_all(query)` en Ecto, qui renvoie le nombre de lignes supprimées.

## 18. Nexus et Spectro se voient dans le code de l'app, et HTTP descend dans le domaine

Remarque de l'utilisateur : « ça me semble être une fuite ». Analyse de Claude.

- **Vu :** Vigie écrit `NexusHTTPError` cinq fois (context, contrôleur, page live,
  tests) et `SpectroClient` une fois (helper de test), alors que l'app n'importe que
  `Roost`. Roost réexporte Nexus et Spectro (`Exports.swift`), donc l'app voit des noms
  de marque qu'elle n'a jamais choisis.
- **Ce qui n'est pas le problème :** utiliser l'API de Spectro (`Repo`, `Query`,
  `@Schema`). Une app Phoenix utilise Ecto directement, et c'est voulu : l'emballer
  donnerait une couche fine qui fuit quand même et prend du retard.
- **Le vrai problème, les couches :**
  - `ScopedRepo`, dans la couche données de Roost, lève `NexusHTTPError(.notFound)`.
    Le test d'isolation de Vigie, qui appelle le context, doit donc attendre une erreur
    HTTP. En Elixir, Ecto lève `Ecto.NoResultsError`, et c'est phoenix_ecto qui en fait
    un 404 via `Plug.Exception`. Roost a déjà l'équivalent, `HTTPErrorConvertible`
    (`ErrorRescue.swift`), mais `ScopedRepo` ne s'en sert pas.
  - `ResourceContext` impose `init(_ conn: Connection)` : le context reçoit la requête
    et lève lui-même le 401. Avec les scopes de Phoenix 1.8, le context reçoit un
    `%Scope{}`, et c'est la couche web qui le construit à partir de `conn`.
- **Pistes :**
  1. `ScopedRepo` lève une erreur de domaine conforme à `HTTPErrorConvertible`. Spectro a
     déjà `SpectroError.notFound(schema:id:)` : il suffirait que Roost conforme
     `SpectroError` à `HTTPErrorConvertible`, avec `.notFound` vers 404. Lu dans le code,
     non vérifié : aujourd'hui, un `repo.get(id)` sur un id inconnu dans un contrôleur
     remonterait sans conversion, donc probablement en 500.
  2. `ResourceContext` construit à partir d'un scope, que la couche web tire de la
     connexion. `@Resource` vient de sortir en 2.6.0 (10 décembre). Changer
     `init(_ conn:)` casserait donc les apps : il faut soit un second initialiseur
     facultatif à partir d'un scope, soit attendre la 3.0.
  3. Un `HTTPError` dans Roost (alias de `NexusHTTPError`). D'après la session Nexus, un
     typealias ne change rien pour `rescueErrors` ni pour l'adaptateur. Aucun document
     n'explique le préfixe, mais sans lui, `HTTPError` serait ambigu dans NexusHummingbird,
     qui importe Nexus et Hummingbird. Vérifié pour Vigie : aucun module de la chaîne
     ne réexporte Hummingbird, donc l'alias ne serait pas ambigu dans une app qui
     n'importe que Roost. Une app qui importe Hummingbird directement devrait écrire
     `Roost.HTTPError`.

## 19. Config de base en prod : pas de `DATABASE_URL`, pas de TLS

- **Statut : publié dans swift-roost 3.1.0**, et Vigie est passée dessus. Avant cette
  version, ça bloquait le déploiement :
  - Roost 3.0.0 crée son `SpectroClient` sans TLS, alors que Spectro 4.1 sait le faire
    (`tlsConfiguration`) ;
  - Fly Managed Postgres ne fournit qu'un `DATABASE_URL`, avec SSL activé.

  Reste un risque, voir #27 : sans `sslmode` dans l'URL, Roost se connecte sans
  chiffrement.

- **Vu (étape 17, choix de l'hébergeur) :** `Database.postgres()` ne lit que `DB_HOST`,
  `DB_PORT`, `DB_USER`, `DB_PASSWORD` et `DB_NAME`, et `Database` n'a aucun champ TLS.
- **Conséquences :**
  1. Fly, Neon, Render et Heroku donnent tous une URL (`DATABASE_URL`). Il faut la
     découper à la main en cinq secrets.
  2. Neon et les autres bases hébergées hors du réseau privé exigent TLS (`sslmode=require`).
     Une app Roost ne peut pas s'y connecter, alors que Spectro sait le faire
     (`DatabaseConfiguration.tlsConfiguration`). Roost ne transmet simplement pas l'option.
- **Attendu :** l'équivalent du `runtime.exs` de Phoenix, c'est-à-dire lire `DATABASE_URL`
  (avec `sslmode`) quand elle existe. À défaut, ajouter un `DB_SSL=require`.
- **Piste :** `Database.postgres()` lit `DATABASE_URL` en premier, et `Database` gagne un
  champ `tls` qui est passé au `SpectroClient` de `RoostApp.main()`, des migrations et
  de `TestApp`.

## 20. ESW recompile tous les templates à chaque modification d'un fichier Swift

- **Mesuré (debug, Swift 6.4, Mac) :** build sans changement en 2 s. Après un `touch` de
  `Jobs/MonitorJobs.swift`, que aucune vue n'utilise : 8,5 s, et le warning de
  `show.esw` réapparaît, ce qui prouve que les templates sont recompilés.
- **Origine :** `ESWBuildPlugin` produit **un seul** fichier, `ESWTemplates.swift`
  (668 lignes pour Vigie), à partir de tous les templates. Il déclare aussi **tous** les
  `.swift` de la target comme entrées, puis `ESWCompilerCLI` réécrit ce fichier sans
  vérifier s'il a changé (`write(toFile:atomically:)`). Toute modification de n'importe
  quel fichier Swift relance donc la génération, puis la compilation de tous les
  templates.
- **Attendu :** la même chose qu'en Elixir, où un module dont la source n'a pas changé
  n'est pas recompilé.
- **Pistes :**
  1. N'écrire le fichier que si son contenu change. Ça ne coûte presque rien, et le
     driver Swift ne recompile plus un fichier inchangé.
  2. Générer un fichier par template. Modifier `status.live.hesw` ne recompilerait plus
     que celui-là.
- **Correction, mesurée ensuite sur une copie propre de Vigie :** les 8,5 s venaient
  surtout de l'état du `.build` de Vigie, qui avait alterné entre le checkout local du
  framework et la 2.6.0 publiée. ESW n'y était pour presque rien. Sur une copie propre,
  en debug avec Swift 6.4 :

  | Cas (vraie modification du contenu) | ESW 1.10.0 | ESW `main` (0c509a7, futur 1.11.0) |
  |---|---|---|
  | modification d'un `.swift` sans rapport | 3,2 s | 3,1 s |
  | modification de `status.live.hesw` | 3,6 s | 3,45 s |
  | build sans changement | 2,3 s | 2,3 s |

  Sur une app de cette taille (25 fichiers Swift, 8 templates), le gain est d'environ
  0,1 s, donc négligeable. Les 7 tests de Vigie passent sur `main`. Sur la cible de test
  d'ESW (63 fichiers Swift, 40 templates), la session ESW mesure un gain de 1,6 s
  (3,6 s → 2,0 s) pour une modification Swift et de 2 s (3,9 s → 1,9 s) pour un
  template : le correctif compte sur une app plus grosse. Pour une app comme Vigie, le
  reste du temps se répartit entre l'édition de liens et le système de build lui-même.
- **Le plancher, mesuré en temps réel sur la même copie :**
  - un `swift build` sans changement prend 4 s, dont 2,3 s affichées par SwiftPM. Le
    reste part dans le démarrage de SwiftPM (manifeste, graphe de paquets) ;
  - une modification d'un `.swift` prend environ 5 s, celle d'un template 5,4 s ;
  - l'ancien système de build (`--build-system native`, déprécié) est pire : 7,5 s
    sans changement, 11 s après la modification d'un template.

  Sous `roost server`, s'ajoute le redémarrage complet du serveur, qui n'a pas été
  mesuré. Il n'existe pas de rechargement à chaud comme sur la BEAM. La seule piste qui
  rendrait instantanée la modification d'un template serait qu'ESW interprète les
  templates depuis le disque en dev. Le chantier est lourd et limité, parce qu'un
  template appelle des méthodes Swift (`uptime(item)`).
- **Leçons pour la mesure :**
  - mesurer sur une copie propre (sources et dépendances résolues, sans les produits de
    build), en alternant les versions ;
  - modifier vraiment le contenu au lieu de faire un `touch`. Avec le correctif, un
    `touch` de template ne régénère rien, ce qui gonflait le gain à 1,2 s dans une
    première mesure. La session ESW l'a signalé.

## 21. Dockerfile généré : chaque modification du code recompile toutes les dépendances

- **Lu dans le template (roost-cli `DockerfileTemplates.swift`), pas encore mesuré :**
  `COPY Package.* ./` puis `swift package resolve` ne mettent en cache que le
  téléchargement. Ensuite, `COPY . .` invalide la couche du `swift build -c release`, et
  NIO, Spectro, Roost, ESW (et swift-syntax, s'il n'est pas précompilé sous Linux)
  repartent de zéro à chaque déploiement.
- **Attendu :** que seuls les fichiers de l'app soient recompilés, comme en local.
- **Piste :** un cache BuildKit sur `.build` :
  `RUN --mount=type=cache,target=/app/.build swift build -c release ...`. Le template
  copie déjà le binaire vers `/release` dans le même `RUN`, donc il marche tel quel.
  Reste à vérifier que `container build` (Apple) et le builder distant de Fly gardent ce
  cache d'un build à l'autre.

## 22. Après la connexion : destination en dur, et `auth_return_to` jamais relu

- **Vu :** pour arriver sur `/monitors` après connexion, l'utilisateur a dû modifier deux
  contrôleurs. `gen auth` écrit `redirect(to: "/")` en dur dans `SessionController` et
  `RegistrationController`.
- **Lu dans le code :** `requireAuth` enregistre bien la page demandée dans la session
  (`auth_return_to`), mais rien ne la relit, ni dans Roost ni dans le code généré.
  Quelqu'un renvoyé vers le login depuis `/monitors/<id>/edit` atterrit donc ailleurs.
  `requireAuth` l'enregistre aussi sur un POST, ce que Phoenix évite (`maybe_store_return_to`
  se limite aux GET).
- **Attendu :** le `UserAuth` de Phoenix, avec `user_return_to || signed_in_path(conn)`
  dans `log_in_user`, la destination par défaut étant définie à un seul endroit.
- **Contournement proposé puis refusé :** relire et effacer `auth_return_to` à la main
  dans le contrôleur, en cinq lignes. Retour de l'utilisateur : « c'est du boilerplate
  de merde ». Il a raison : cette logique appartient au framework. Dans Phoenix, le
  contrôleur appelle `UserAuth.log_in_user(conn, user)` et rien d'autre.
- **API visée :**
  ```swift
  // App.swift : la destination par défaut, définie une seule fois (le « root to: » voulu)
  var signedInPath: String { "/monitors" }
  // SessionController et RegistrationController : une seule ligne
  return conn.loginUser(user, token: token).redirectAfterLogin()
  ```
  - `RoostApp.signedInPath`, à `"/"` par défaut, comme les autres défauts de
    `RoostApp`.
  - `redirectAfterLogin()` lit et efface `auth_return_to`, sinon redirige vers
    `signedInPath`.
  - `loginUser` renvoie une `Connection` et non un tuple : le token est déjà passé en
    paramètre, donc le `.0` ne sert à rien.
  - `requireAuth` n'enregistre la page demandée que pour un GET.
  - `gen auth` génère cette ligne.
- **Calendrier :** l'AGENTS.md de swift-roost indique qu'une 3.0 est en cours sur `main`.
  C'est le moment pour les changements cassants (le tuple de `loginUser`, et aussi les
  frictions 18 et 23).

## 24. Un build qui échoue noie l'erreur dans des pages de sortie

- **Vu :** quand le build plante, on obtient « une stack trace de zinzin » (l'utilisateur,
  10 décembre). Exemple pendant cette session : pour une seule erreur clang, SwiftPM a
  affiché des dizaines de `warning: Stale file …`, puis la ligne de commande complète du
  compilateur et le chemin de son fichier de réponse. À chaque build réussi, le warning
  de dépréciation de `show.esw` réapparaît aussi, sur dix lignes.
- **Origine :** `roost build` et `roost server` lancent `swift build` en lui laissant le
  terminal (`Build.swift`, `runBuildSync`). Le CLI n'a donc aucune prise sur la sortie,
  alors qu'il utilise Noora partout ailleurs. Ensuite, en cas d'échec, il affiche
  « Check the compiler output above for errors ».
- **Attendu :** une sortie comme celle de `mix compile` : les erreurs, avec le fichier et
  la ligne relatifs au projet et l'extrait de code, puis un compte. Le bruit de SwiftPM
  (commandes, fichiers de réponse, `Stale file`) et les warnings des dépendances restent
  masqués, sauf avec `--verbose`.
- **Piste :** capturer la sortie de `swift build` dans un `Pipe` et filtrer les
  diagnostics (`chemin:ligne:col: error|warning: message` et leurs lignes d'extrait).
  Le CLI les rend ensuite avec Noora, en mettant les erreurs en premier. Si aucun
  diagnostic n'est reconnu (erreur d'édition de liens ou de clang), il affiche les
  dernières lignes utiles et suggère `--verbose`.

## 25. Un test de bout en bout ne peut pas tourner dans une transaction annulée

- **Vu (test de bout en bout, 10 décembre) :** l'inscription par le formulaire répond 500,
  avec « SpectroError: Transaction already started ». `AccountsContext.register`, généré
  par `gen auth`, ouvre une transaction (`repo.transaction`), et Spectro refuse une
  transaction dans celle de `withTestRollback`. La doc de `withTestRollback` le dit, mais
  ça veut dire que le parcours le plus banal, s'inscrire, ne peut pas être testé en
  rollback.
- **Statut : corrigé dans Roost 3.0.0** (Spectro 4.1). Une transaction ouverte dans une
  autre devient un `SAVEPOINT`. Vigie est passée sur 3.0.0, et l'inscription marche dans
  `withTestRollback`.
- **Deuxième limite, encore ouverte en 3.0.0 :** si on passe un repository à `TestApp`,
  ses jobs n'ont plus aucune base. La doc de `TestApp(repository:)` le dit : « Skips
  creating a database client, so jobs get no `JobContext.spectro` ». Vigie n'y gagne
  donc rien : son test de bout en bout lance le vrai job cron, et ce job doit voir le
  moniteur créé par le formulaire. Le test reste hors rollback. La #6 sur `main`
  ajoute `pubSub` et `mailer` au `JobContext`, mais pas le repository du test.
- **Attendu :** le sandbox d'Ecto, où une transaction imbriquée devient un `SAVEPOINT` et
  où tout le code de l'app, jobs compris, voit la même connexion.
- **Contournement dans Vigie :**
  - `withCommittedTestDatabase` (`TestSupport.swift`) écrit vraiment dans `vigie_test` ;
  - le test utilise des e-mails uniques en `@e2e.vigie.test` et les supprime avant et
    après, même en cas d'échec ;
  - `TestApp(Vigie.self)` ouvre sa propre connexion, donc le job cron
    (`app.jobs.triggerScheduled`) voit les données et pingue pour de vrai.
- **Piste restante (confirmée par la session Spectro) :**
  - En 4.1, tout `repository()` du même client rejoint la transaction, à condition que
    la tâche ait hérité des valeurs task-local du corps : un `Task.detached` ou un worker
    lancé ailleurs n'y a pas accès.
  - Dans un `TestApp`, `push` et `triggerScheduled` exécutent le job dans la tâche du
    test. Il suffirait donc que `TestApp` donne à `jobQueue.spectro` le client qui a
    ouvert la transaction.
  - Spectro a aussi `spectro.sandbox { repo in … }`, l'équivalent du sandbox d'Ecto, où
    chaque requête a son savepoint. `withTestRollback` pourrait reposer dessus.
  - Transmis à la session swift-roost.
- **Statut : fait côté Roost** (écrit et testé, pas encore sur `main`, en attente du feu
  vert pour pousser) :
  - `JobContext.repo()` renvoie le repository passé à `TestApp(…, repository:)`, ou
    sinon celui de `context.spectro`, comme `conn.repo()` ;
  - `withTestDatabase(App.self)` tourne dans `spectro.sandbox` ;
  - à la publication, Vigie remplacera `context.spectro?.repository()` par
    `context.repo()` dans ses jobs. Son test de bout en bout passera alors à
    `withTestDatabase(Vigie.self)` + `TestApp(Vigie.self, repository: repo)`, sans
    nettoyage manuel.

## 26. `roost gen dockerfile` : prochaines étapes fausses, et un build qui manque de mémoire

- **Vu :**
  - le CLI conseille `docker build -t Vigie .`, alors qu'un nom d'image doit être en
    minuscules ;
  - les étapes ne parlent ni des variables d'environnement (`ROOST_URL` est obligatoire
    en prod, `DB_*`), ni de `db setup` ou `migrate up` avant le premier lancement ;
  - l'en-tête « Next steps: » sort vide, avant « Takeaways ».
- **Vu au build avec `container` d'Apple :**
  - la compilation release est tuée par manque de mémoire (« signal 9 », « cannot
    allocate memory »). Le builder de `container` 1.5.0 fait tourner BuildKit dans un
    cgroup plafonné à 2 Go (`memory.max`), quelles que soient les options de
    `container builder start`. Même recréé avec `--memory 16g`, et même si
    `/proc/meminfo` y affiche 16 Go, le build meurt au même endroit. Le même
    `swift build -c release` passe dans un `container run -m 16g swift:6.3.3-noble`,
    en 7 minutes. C'est un piège de l'outil d'Apple, mais un guide de déploiement Roost
    devrait prévenir que la compilation release demande plus de 2 Go. Sur Fly, le build
    se fait sur leurs machines, donc ça ne bloque pas le déploiement ;
  - `container build` lit aussi `.build/` malgré le `.dockerignore`, et échoue si un
    `swift build` tourne en même temps. C'est un problème de l'outil d'Apple, pas de
    Roost.
- **Pistes :** une commande juste (`-t vigie`), les étapes env et migration, et une note
  sur la mémoire : au moins 16 Go, ou `swift build -j 4`.
- **Statut : fait côté roost-cli** (écrit et testé, pas encore sur `main`) :
  - `gen dockerfile` donne un nom d'image en minuscules, les variables d'environnement
    à fournir et `db setup` ;
  - l'en-tête vide a disparu ;
  - l'article sur le déploiement prévient que la compilation release demande plus de
    2 Go.

  Le cache de build du Dockerfile (#21) reste ouvert.

## 27. `DATABASE_URL` sans `sslmode` : connexion non chiffrée

- **Vu (lecture de swift-roost 3.1.0, préparation de Fly) :**
  - la doc de `Database.postgres()` dit que sans `sslmode`, la connexion n'est pas
    chiffrée, et que `prefer` ou `allow` arrêtent l'app au lancement ;
  - libpq, lui, utilise `prefer` par défaut ;
  - la doc de Fly Managed Postgres dit : « SSL is enabled by default on all MPG
    connections. You do not need to set `sslmode` in your connection string. »
- **Risque :** l'URL que pose `fly mpg attach` n'a peut-être pas de `sslmode`. Vigie se
  connecterait alors en clair, ou serait refusée si le serveur exige TLS. Pas encore
  vérifié sur Fly.
- **Mesuré par la session swift-roost :** face à un PostgreSQL qui refuse les
  connexions en clair, une URL sans `sslmode` échoue avec « pg_hba.conf rejects
  connection for host …, no encryption ». Avec `?sslmode=require`, elle passe en TLS.
- **Dans Vigie :** `Database.postgres(database: "vigie", tls: Roost.env == .prod ?
  .require : nil)`. En prod, la connexion est chiffrée, quelle que soit l'URL.
- **Publié dans swift-roost 3.2.0 :** l'erreur de connexion conseille
  `?sslmode=require` ou `tls: .require`. Le défaut est inchangé : sans `sslmode`, pas
  de chiffrement.
- **Décision laissée à l'utilisateur : le défaut lui-même.**
  - Aujourd'hui, c'est le défaut de Phoenix : en clair, sauf si l'app demande TLS.
  - `require` par défaut en prod pour un hôte distant serait plus sûr, mais arrêterait
    les apps dont la base, sur un réseau privé, n'a pas TLS.
  - Un vrai `prefer` demande que Spectro accepte un mode TLS, ce qu'il ne fait pas
    encore.
- **Contournements :**
  - remettre `DATABASE_URL` avec `?sslmode=require` à la main, ce qui fait manipuler le
    mot de passe ;
  - ou `Database.postgres(database: "vigie", tls: .require)` en prod.
- **Pistes :**
  - un défaut sûr en prod : `require` quand l'hôte n'est pas local ;
  - ou au moins un avertissement au lancement en prod quand la connexion n'est pas
    chiffrée.

## 28. `roost gen` n'a pas de vraie TUI

- **Vu (roost-cli 3.3.0, 10 décembre) :** « pq on a pas une TUI de zinzin ici ptn?? »
  - `roost gen` sans sous-commande affiche l'aide d'ArgumentParser au lieu de proposer
    les générateurs.
  - `roost gen schema` lance bien un assistant (`GeneratorWizard`), mais il commence par
    une question nue (« Model name █ »), sans titre ni étapes. Il ne ressemble pas à un
    assistant, et l'utilisateur l'a quitté au bout de 3 s.
  - L'assistant n'existe que pour `schema` et `resource`, pas pour `live` (celui que Vigie
    a utilisé), `html`, `json`, `context`, `migration` ou `auth`.
  - C'est un enchaînement de questions : on ne voit pas les champs déjà saisis, on ne
    peut pas revenir corriger un champ, et on ne sait pas quels fichiers vont être
    écrits avant de confirmer.
- **Attendu :** une vraie TUI, comme Laravel Prompts ou les formulaires de Charm :
  - `roost gen` seul propose les générateurs dans une liste filtrable, avec leur
    description ;
  - un en-tête dit ce qui va se passer, avec les étapes (Modèle, Champs, Options,
    Aperçu) ;
  - un tableau des champs se met à jour à chaque ajout, et on peut choisir un champ
    pour le modifier ou le supprimer ;
  - un aperçu liste les fichiers à écrire, la migration et la commande en une ligne,
    avant la confirmation ;
  - toute la sortie passe par Noora (voir #24).
- **Ce que Noora 0.57.5 offre déjà :** `selectableTable`, `paginatedTable`, `table`,
  `collapsibleStep`, et les prompts à choix (avec filtre), texte et oui/non. Une TUI
  plein écran n'est pas nécessaire : ces composants suffisent.
- **Statut : publié dans roost-cli 3.4.0.** `roost gen` seul propose une liste
  filtrable. Les générateurs posent leurs questions avec un en-tête d'étapes, les
  champs en tableau, une étape de revue et un aperçu des fichiers, des routes et du SQL.

## 29. Pas moyen d'ajouter Tailwind à une app existante

- **Vu (refonte visuelle de Vigie, 10 décembre) :**
  - `roost new --tailwind` télécharge Tailwind v4 dans `.build/tailwindcss`, et
    `roost build`/`roost server` compilent `Public/css/input.css` en `app.css` ;
  - mais aucune commande ne fait ça pour une app déjà créée avec Pico, comme Vigie. Il
    faut télécharger le binaire à la main, au bon endroit et pour la bonne plateforme
    (`Platform.tailwindBinaryName`).
- **Attendu :** l'équivalent de `mix tailwind.install`, par exemple
  `roost setup tailwind`. Il télécharge le binaire, écrit `input.css` et retire le
  `<link>` de Pico du layout.
- **Aussi :** le Dockerfile copie `Public/` tel quel. Avec Tailwind, `app.css` doit
  donc être compilé avant le build de l'image, ou dans l'image.

## 30. Un paramètre utilisé seulement dans `#live` a l'air inutile, et SwiftFormat le casse

- **Vu (refonte, composants ESW, 10 décembre) :**
  - `Card.render(flush:content:)` n'utilise `content` que dans
    `#live("""<section …>{content}</section>""")` ;
  - SwiftFormat, avec sa règle `unusedArguments` active par défaut, ne lit pas la chaîne
    et réécrit `content:` en `content _:` à l'enregistrement ;
  - le build échoue alors sur « cannot find 'content' in scope », avec en note
    « macro expansion #live:6:24 », plus deux warnings trompeurs : « 'classes' was never
    used », parce que la macro ne s'étend plus.
- **Reproduit :** `swiftformat` renomme le paramètre, `swift format`, celui d'Apple avec
  le `.swift-format` généré par `roost new`, ne le fait pas.
- **Contournement :** `// swiftformat:disable unusedArguments` en tête du fichier des
  composants.
- **Pistes ESW :**
  - quand un identifiant du template n'existe pas, mais qu'un paramètre porte ce label
    avec `_` comme nom interne, l'erreur pourrait le dire : « content is the label of a
    parameter named _; a formatter may have renamed it » ;
  - la page « Components and slots » et `Troubleshooting.md` pourraient prévenir pour
    SwiftFormat et donner la directive.
- **Statut : publié dans ESW 1.12.0**, que Vigie utilise depuis le 11 décembre. Avant :
  fait dans ESW en local, en attente de la décision de l'utilisateur :
  - avec `content _:`, `#esw`, `#hesw` et `#live` ajoutent un warning qui nomme la cause
    (« only the argument label of a parameter named '_' … a formatter such as
    SwiftFormat (unusedArguments) may have renamed the parameter ») ;
  - la doc couvrait déjà le cas (`Troubleshooting.md`, « A variable disappears after
    saving Swift »). Elle donne maintenant le texte de l'erreur et la directive pour un
    fichier entier, avec un renvoi depuis « Components and slots » ;
  - non couvert : `_ count:` devient `_:`, le nom disparaît, et seule la doc aide.
  - Vigie garde sa directive.

## 31. Dans Safari, le flux de la page live se rouvre chaque seconde (en diagnostic)

- **Vu (10 décembre, `roost server`, page `/monitors`) :** le log montre un
  `GET /monitors/_live/:live_id/stream → 200` par seconde, toujours avec le même
  `live_id`. Normalement, il n'y en a qu'un par page : le flux reste ouvert, avec un
  battement toutes les 15 s.
- **Lecture :** une seconde, c'est le `retry: 1000` que Roost envoie au navigateur. Le
  flux se ferme donc après au moins un message et `EventSource` le rouvre. Chaque
  reconnexion renvoie l'instantané en cache (`mount` ne repasse pas), mais Roost ne
  diffuse qu'aux pages dont le flux est ouvert : un check qui tombe pendant une coupure
  n'arrive pas.
- **Écarté :**
  - `esw-live.js` n'est chargé qu'une fois ;
  - le client ESW ne se reconnecte jamais tout seul à 1 s fixe (backoff de 250 ms à 5 s) ;
  - ni Hummingbird ni Roost n'ont de timeout ;
  - le live-reload de dev a sa propre URL (`/_roost/live-reload`).
- **Suspect :** dans `LiveSession.subscribe()`, une connexion nouvelle ferme
  l'ancienne. Deux clients sur le même `live_id` se renverraient la balle exactement à
  ce rythme.
- **Mesuré dans Safari 27.3 :** nouveau `live_id` après rechargement, et ça continue.
  Chaque requête porte `Last-Event-ID: 1` : c'est `EventSource` qui relance une
  connexion tombée, pas le client ESW, qui ouvrirait un `EventSource` neuf sans cet
  en-tête. `/_roost/live-reload`, servi avant les plugs, reste ouvert.
- **Reproduit en processus, sans HTTP : le flux reste ouvert plus de 3 s.**
  - Dans une copie de swift-roost, avec une page sans sujet et une page avec sujet
    PubSub, avec et sans `Last-Event-ID`.
  - Dans une copie de Vigie, à travers toute sa chaîne de plugs : inscription,
    `/monitors`, puis le flux.
  - Roost, ESW et les plugs de Vigie ne ferment donc pas le flux. Reste le transport :
    l'adaptateur Hummingbird de Nexus, Hummingbird 2.29.0 ou Safari. Leur code a
    l'air sain.
  - Le logger note la durée jusqu'aux en-têtes (`beforeSend`) : ses ~5 ms ne disent
    rien de la durée de vie du flux.
- **Seulement dans Safari (vérifié par l'utilisateur) :** dans un autre navigateur, une
  seule requête `stream` reste ouverte et les logs restent calmes.
- **Les en-têtes de Safari n'y sont pour rien :** rejoués à l'identique dans la
  reproduction (`Accept-Encoding: gzip, deflate`, `Pragma`, `Priority: u=3, i`,
  `Sec-GPC`, `Referer`, `User-Agent`, `Last-Event-ID: 1`), le flux reste ouvert. C'est
  donc Safari qui ferme la connexion.
- **Ce qui distingue le flux qui tient dans Safari (`live-reload`) de celui qui tombe :**

  | | `/_roost/live-reload` (tient) | flux live (tombe) |
  |---|---|---|
  | `Content-Type` | `text/event-stream` | `text/event-stream; charset=utf-8` |
  | `Cache-Control` | `no-cache` | `private, no-store, no-transform` |
  | corps | `.stream` | `.producer` (`sseEvent`) |
  | premier message | `event: boot`, quelques octets | `id: 1`, `retry: 1000`, ~10 Ko de JSON |
  | chaîne de plugs | aucune | toute (dont `X-Request-Id`) |

- **Recherche :** aucun bug WebKit connu pour ce symptôme.
- **Dans une fenêtre privée de Safari, le flux tient** : la requête `stream` reste en
  attente, comme `live-reload`, et le log ne montre qu'un flux par chargement de page.
  La console est vide. Ce qui coupe est donc propre à la fenêtre normale : très
  probablement une extension, puisque la fenêtre privée n'en montre que 4 sur 8.
  À confirmer en les désactivant une par une.
- **Le réseau est hors de cause :** Chrome et Firefox gardent un seul flux ouvert à
  travers `roost server` et Hummingbird. `Last-Event-ID` n'est pas le déclencheur non
  plus : la première connexion de Safari, qui ne l'envoie pas, tombe déjà, sinon il n'y
  aurait pas de reconnexion.
- **Pas reproductible en test :** `TestApp.collectSSE` ne lit que les corps `.stream`.
  `sseEvent`, que le flux live utilise, renvoie un `.producer` : `collectSSE` répond
  alors `[]` sans erreur, et `request` lève `UnsupportedResponseBody`. Le flux d'une
  page live ne se teste donc pas avec RoostTest. La session swift-roost l'a mis dans sa liste. Elle ne le
  change pas tout de suite : `collectSSE` promet que l'abonnement existe avant `action`,
  alors qu'un corps `.producer` ne s'abonne qu'au moment où il commence à tourner.

## 32. En dev, chaque modification du code déconnecte l'utilisateur

- **Statut : publié dans swift-roost 3.3.0** (`CookieSessionStore`), appliqué dans Vigie
  le 11 décembre. `SessionTests` vérifie qu'une session ouverte sur un serveur s'ouvre
  sur un autre, et que la déconnexion invalide aussi une copie du cookie.

- **Vu (10 décembre) :** après `[roost] Server restarted.`, la page ouverte reçoit
  `GET /monitors/_live/…/stream → 303` vers `/auth/login`, puis `/monitors → 303`. Il
  faut se reconnecter après chaque modification enregistrée.
- **Origine :** `roost gen auth` laisse `sessionStore: MemorySessionStore()`. Les
  sessions vivent dans la mémoire du processus, que `roost server` relance à chaque
  build. Roost n'offre que `MemorySessionStore` et `KeyValueSessionStore`, en mémoire
  ou sur Valkey. Il n'y a ni session dans un cookie signé, ni store PostgreSQL.
- **Attendu :** comme Phoenix, dont la session vit dans un cookie signé et survit au
  redémarrage, rester connecté entre deux builds.
- **Pistes :**
  - une session en cookie signé, ou un store PostgreSQL, par défaut ;
  - au minimum, en dev, un store qui survit au relancement, par exemple un fichier
    sous `.build/`.

## 33. Une minute sans base de données fait planter tout le serveur

- **Vu (10 décembre, 22:34, `roost server`) :**
  - la VM du conteneur PostgreSQL de dev meurt, Postgres dira au redémarrage « not
    properly shut down ». Cause probable : disque plein, avec 5 Go libres sur 926 ;
  - le serveur journalise une minute de `Connect timeout (10 s)`, puis
    `connectionCreationCircuitBreakerTripped`, `[Jobs] Failed: to schedule job` et
    `Failed to acquire scheduler lock` ;
  - puis `Fatal error: Error raised at top level: ConnectionPoolError(...)`. Le
    processus entier s'arrête, pages sans base comprises, après 86 s de backtrace.
- **Attendu :** comme Oban sous un superviseur, le planificateur journalise l'erreur
  et réessaie, et le serveur HTTP continue de répondre : `/health` peut dire que la
  base manque. En prod, Fly relancerait la machine, mais en dev `roost server` reste
  planté jusqu'à ce qu'on le relance.
- **Origine probable :** l'erreur du planificateur de jobs remonte jusqu'au
  `try await` de `RoostApp.main()`.

## 34. En dev, la config par l'environnement n'a pas d'endroit où vivre dans le dépôt

- **Vu (passage à swift-roost 3.2.0) :**
  - avec #9 corrigé, Mailpit se configure par `ROOST_SMTP_URL` ;
  - mais ni Roost ni `roost server` ne lisent de fichier d'environnement, donc en dev,
    il faut exporter la variable dans son shell avant chaque `roost server` ;
  - Vigie la met dans un `mise.toml` (`[env]`), ce qui suppose que chaque développeur
    a mise et lance `mise trust`.
- **Attendu :** une config de dev versionnée avec l'app, comme `config/dev.exs` pour
  Phoenix ou `config/environments/development.rb` pour Rails.
- **Pistes :**
  - `roost server` charge un fichier d'environnement de dev, sans secrets, versionné ;
  - ou rendre public `Mailer.environmentDelivery`, la seconde piste de #9, pour écrire
    « Mailpit en dev, le défaut ailleurs » dans `RoostApp.mailer`.

## 35. `roost gen resource` écrit le formulaire deux fois

- **Vu (refonte, étape 5) :**
  - `gen resource` écrit `new.esw` et `edit.esw` (`GeneratorTemplates.newTemplate` et
    `editTemplate`), chacun avec sa copie des champs ;
  - le moindre changement de formulaire est donc à faire deux fois. L'utilisateur l'a
    remarqué en restylant `edit.esw` après `new.esw`.
- **Attendu :** Phoenix 1.7 génère un seul composant `<.monitor_form>` (un fichier
  `monitor_form.html.heex`) que `new` et `edit` appellent.
- **Ce qu'ESW permet déjà :** un composant `<.monitor-form form=… action=… method=…
  submit=… cancel=…>` que les deux pages appellent. Vigie l'a fait dans
  `Views/monitors/MonitorForm.swift`, et le CSRF de `<.form>` marche à l'intérieur.
- **Piège en chemin :** dans le `#live("""…""")` d'un composant, `form[\Monitor.name]`
  ne compile pas, parce que `\M` est un échappement invalide dans une chaîne Swift. Il
  faut sortir le champ dans une variable avant le template, alors que la même
  expression marche telle quelle dans un fichier `.esw`.
- **Piste :** que `gen resource` écrive `MonitorForm.swift` et deux pages qui
  l'appellent.
- **Statut : publié dans roost-cli 3.8.0** :
  `gen resource` écrit un seul `form.esw`, avec un composant `<Model>Form`
  (`@ESWTemplate("form.esw")`) que `new.esw` et `edit.esw` appellent. Le formulaire
  reste un fichier, donc le piège du `\M` ne se pose plus.

## 36. Une nouvelle migration casse les tests sans dire quoi faire

- **Vu (historique des pannes, avec `roost gen schema Incident …`) :**
  - après la migration de la base de dev, `swift test` échoue dans 4 tests sur
    `relation "incidents" does not exist` ;
  - `withTestDatabase` ne migre pas la base de test, et l'erreur ne dit pas qu'il faut
    lancer `ROOST_ENV=test roost migrate` ;
  - `gen schema` ne le dit pas non plus dans ses prochaines étapes.
- **Attendu :** Phoenix lance `ecto.create` et `ecto.migrate` avant `mix test` (l'alias
  `test` des apps générées), donc une nouvelle migration ne demande rien de plus.
- **Pistes :** `withTestDatabase` applique les migrations en attente avant d'ouvrir son
  bac à sable, ou au moins une erreur qui nomme la commande.
- **Statut : publié dans swift-roost 3.5.0** :
  au premier appel d'un processus de test, `withTestDatabase` applique les migrations
  en attente, sous le verrou de migration de Spectro. Si elles échouent, chaque test
  échoue avec le message de PostgreSQL et `ROOST_ENV=test roost db setup`.

## 37. Ajouter un champ : la page d'édition l'efface si on oublie sa vue

- **Vu (webhook, ajout de `webhookUrl` au monitor) :**
  - `gen resource` écrit `MonitorEditView` avec ses valeurs recopiées à la main :
    `["name": …, "url": …]` ;
  - ajouter un champ demande de le mettre dans `Permitted`, dans le formulaire, *et*
    dans ce dictionnaire ;
  - si on oublie le dictionnaire, rien ne casse : la page d'édition montre le champ
    vide, et l'enregistrer remet la valeur à `nil` (un champ optionnel vide devient
    `nil`). La donnée disparaît sans erreur.
- **Attendu :** Phoenix construit le formulaire d'édition depuis le changeset de
  l'enregistrement (`to_form(Monitors.change_monitor(monitor))`), donc tout champ du
  schéma y est.
- **Piste :** `FormValues(monitor, Monitor.editable)`, qui lit dans l'enregistrement les
  champs que `Permitted` liste, et une vue d'édition générée qui l'utilise.
- **Vigie :** un test de bout en bout vérifie que la page d'édition montre le webhook.
- **Statut : publié dans swift-roost 3.5.0** :
  `FormValues(record, permitted)` lit dans l'enregistrement chaque champ permis, et la
  vue d'édition générée l'utilise. Vigie peut s'en servir.

## 38. `roost gen migration` affiche « Success » après avoir échoué à l'enregistrer

- **Vu (dans le bac à sable de Claude, qui n'avait pas le droit d'écrire `App.swift`) :**
  - `Error: You don't have permission to save the file "App.swift"`, puis
    `✔ Success` et `create …_add_webhook_url_to_monitors.swift` ;
  - la migration existe mais n'est pas dans le `MigrationRegistry`, donc
    `roost migrate` ne la voit pas. Rien ne le signale.
- **Attendu :** un échec partiel finit en échec, avec la ligne à ajouter à la main.
- **Statut : publié dans roost-cli 3.8.0** :
  un générateur qui ne peut pas enregistrer `App.swift` sort avec le code 1 et affiche
  les lignes à ajouter à la main. Le « ✔ Success » venait de la 3.7.0 installée, qui
  affichait chaque fichier créé comme un succès.
- **Suite (14/12) : Vigie passe sur swift-roost 4.1.0 et `migrations: .discovered`.**
  - Le plugin `RoostMigrations` liste `Migrations/` à la compilation : d'abord le
    dossier SQL, puis les migrations Swift triées par identifiant.
  - `App.swift` n'a plus de liste à tenir, et roost-cli 3.11.0 n'y touche plus.
  - Les 15 migrations restent reconnues comme appliquées sur `vigie_dev` et sur
    `vigie_scratch`, parce que chaque fichier porte le nom de son `static let id`.
  - Une migration mal nommée, ou un autre fichier `.swift` posé directement dans
    `Migrations/`, est une erreur de compilation. Les helpers vont dans un
    sous-dossier.

## 39. Un champ vide reçoit deux erreurs

- **Vu (formulaire d'ajout, URL laissée vide) :** « can't be blank » puis « Enter an
  http:// or https:// URL » sous le même champ.
  - `.required(\.url)` et la règle de format tournent toutes les deux sur `""` ;
  - la règle intégrée `.url(\.url)` fait pareil : son motif `^https?://.+` refuse `""`,
    donc « is not a valid URL » s'ajoute aussi.
- **Attendu :** Ecto change `""` en `nil` au cast (`empty_values`). `validate_format`
  ne voit donc pas le champ, et seul `validate_required` parle.
- **Pistes :** les règles autres que `required` ignorent une chaîne vide, comme elles
  ignorent déjà un optionnel à `nil` ; ou une stratégie qui s'arrête à la première
  erreur de chaque champ.
- **Vigie :** la règle de l'URL laisse passer `""` ; un test vérifie qu'il n'y a qu'un
  message.
- **Statut : publié dans swift-roost 3.5.0** (1e8b8b9). Les règles
  autres que `required` (format, URL, e-mail, longueur, inclusion, `custom`…) sautent
  un texte vide, comme Ecto qui convertit "" en `nil`. Vigie peut retirer son
  `url.isEmpty ||`.

## 40. Un job oublié dans `JobQueue.postgres(…)` passe tous les tests

- **Vu (webhook, `SendWebhookJob` poussé depuis `CheckMonitorJob`) :**
  - `PostgresJobQueue` refuse un job qu'il ne liste pas : « runs only the jobs it
    lists » ;
  - `TestApp` utilise toujours un `InMemoryJobQueue`, qui accepte n'importe quel job ;
  - oublier `SendWebhookJob.self` dans `App.jobs` passe donc tous les tests, et ne casse
    qu'en dev ou en prod. Le check en cours échoue alors après avoir été enregistré, et
    le mail d'alerte qui suit ne part pas non plus.
- **Attendu :** avec Oban, on ne liste pas les workers : n'importe quel module
  `Oban.Worker` peut être mis en file. Cette erreur n'existe pas.
- **Pistes :** que le queue de `TestApp` refuse, comme en prod, les jobs que
  `App.jobs` ne liste pas ; ou que `JobQueue.postgres` accepte tout job, comme Oban.
- **À côté :** `RetryStrategy.maxAttempts` est interne, donc un test ne peut pas écrire
  `failedAttempts(…) == Job.retryStrategy.maxAttempts`. Il recopie le 5.
- **Statut : publié dans swift-roost 3.5.0** (2c11c25). Quand
  `App.jobs` est un `PostgresJobQueue`, la file de `TestApp` n'accepte que les jobs
  qu'il liste ou que `scheduledJobs` planifie, avec la même erreur que le serveur, même
  depuis un job lancé directement. `RetryStrategy.maxAttempts` est public : le test de
  Vigie s'en sert à la place de son 5 recopié.

## 41. Une page live a un titre fixe

- **Vu (page d'un monitor passée en live) :** `live(_:_:title:)` prend une `String` par
  route. La page `/monitors/:id` s'appelle donc « Monitor » dans l'onglet, alors que
  `conn.render(_:title:)` affichait le nom du monitor.
- **Attendu :** dans Phoenix, une LiveView assigne `page_title` dans `mount` ou
  `handle_params`, et le client met à jour l'onglet à chaque rendu.
- **Pistes :** un `title(_ state:)` optionnel sur `LivePage`, que le rendu initial et
  les mises à jour envoient au navigateur.
- **Statut : publié dans ESW 1.14.0** (4d9ce05) **et swift-roost 3.5.0** (9648e99).
  Une page live peut déclarer
  `func title(_ state: State) -> String?`. La première réponse s'en sert pour son
  `<title>`, et chaque mise à jour change `document.title`.

## 42. Passer la page `show` d'une ressource en live : l'ordre des routes est un piège

- **Vu :** pour rendre `/monitors/:id` live, il faut :
  - `@Resource(except: [.index, .show])` ;
  - un `live("/monitors/:id", MonitorLive())`, déclaré **après**
    `resources("/monitors", …)`.
  Le routeur prend la première route qui correspond. Déclarée avant, la page live
  reçoit `/monitors/new`, lit « new » comme un id, et répond 404.
- **Attendu :** Phoenix a la même règle d'ordre, mais `phx.gen.live` écrit les routes
  `live "/monitors/new"` avant `live "/monitors/:id"`, sans `resources` pour une
  ressource live.
- **Pistes :** que le routeur préfère un segment fixe à un paramètre, quel que soit
  l'ordre ; ou que `roost routes` signale une route masquée par une autre.
- **Statut : publié dans swift-roost 3.5.0** (d480e9f). Le routeur
  essaie la route la plus précise d'abord : segment fixe, puis paramètre, puis joker ;
  à égalité, l'ordre de déclaration compte. Un `live("/monitors/:id")` déclaré avant
  `resources("/monitors")` ne capte plus `/monitors/new`.

## 43. Un template qu'aucune vue ne nomme casse le build sans le dire

- **Vu :** en préparant `show.live.hesw` à côté de `show.esw`, avant que
  `MonitorShowView` ne passe au nouveau fichier, le build échoue avec
  `show.live.hesw:5:24: cannot find 'monitor' in scope`, une erreur par variable. Le
  plugin compile chaque template du dossier, et un template qu'aucun `@ESWTemplate` ne
  nomme est compilé hors de toute vue.
- **Attendu :** un message du type « no @ESWTemplate names show.live.hesw ».
- **Pistes :** que le plugin ignore, ou signale clairement, un template sans vue.
- **Statut : publié dans ESW 1.14.0** (2124821). Le plugin
  compile toujours chaque template : un template sans vue devient une fonction dont
  les paramètres viennent de son en-tête `<%! %>`. Sans en-tête, le build ajoute
  maintenant un warning qui nomme la variable inconnue et propose les deux solutions :
  nommer le template depuis une vue avec `@ESWTemplate`, ou déclarer ses entrées,
  comme `<%! var monitor: Monitor %>`.

## 44. `show.live.esw` compile comme un template statique, et l'erreur tombe ailleurs

- **Vu (page d'un monitor passée en live) :** l'utilisateur a nommé son template
  `show.live.esw` au lieu de `show.live.hesw`. Le fichier compile comme un template
  `.esw` classique, dont le `render()` renvoie une `String`. La seule erreur est dans
  `MonitorLive.render` : `cannot convert return expression of type 'String' to return
  type 'ESWLiveRender'`. Rien ne parle de l'extension.
- **Ce qui piège :** le `.live` du nom ne sert à rien sans `.hesw`.
- **Attendu :** Phoenix n'a qu'une extension, `.html.heex`, pour les vues mortes comme
  pour les vues live.
- **Pistes :** un warning du plugin sur un fichier `*.live.esw`, ou sur un `.esw` qui
  contient des attributs HESW (`:if=`, `:for=`).
- **Statut : publié dans ESW 1.14.0** (89476d3). Un template `*.live.esw` reçoit un warning sur sa première ligne :
  « 'monitors/show.live.esw' is a text template, so it renders a String: only
  .live.hesw templates are live. Rename it to show.live.hesw. » C'est aussi documenté
  dans Troubleshooting. Le second warning n'a pas été fait : un `.esw` peut produire
  légitimement du texte avec ces attributs, un template Vue par exemple.

## 45. Un hook JS ne sait pas d'où importer `registerHooks`

- **Vu (infobulle du graphique de latence, premier hook de Vigie) :**
  - ESW garde les hooks enregistrés dans une `Map` du module `esw-live.js`. Un hook
    n'est connu que s'il est enregistré dans le module que la page a chargé ;
  - Roost sert ce module sous le chemin de chaque page live :
    `/monitors/<id>/_live/assets/esw-live.js` pour un monitor, `/monitors/_live/…` pour
    la liste. Un navigateur charge un module par URL, donc chaque page a sa copie ;
  - un `Public/js/hooks.js` commun ne peut donc pas écrire un `import` fixe. La doc
    d'ESW montre `import { registerHooks } from "/_live/assets/esw-live.js"`, une URL
    que Roost ne sert pas.
- **Contournement de Vigie :** `hooks.js` cherche la balise
  `<script src$="/_live/assets/esw-live.js">` de la page et fait un `import()` de son
  URL, ce qui donne le module même que la page exécute. Ça marche (vérifié dans Chrome),
  mais il faut le savoir.
- **Attendu :** dans Phoenix, `app.js` importe `LiveSocket` une fois et lui passe
  `hooks` : `new LiveSocket("/live", Socket, {hooks})`.
- **Pistes :** servir le client à un chemin fixe pour toute l'app, par exemple
  `/_live/assets/esw-live.js`, que la page charge et que l'app peut importer ; ou un
  registre global, comme `window.eswHooks` lu par le client.
- **Statut : publié dans swift-roost 3.6.0 et ESW 1.15.0.** Chaque page live charge le
  client depuis un chemin fixe pour toute l'app, `/_live/assets/esw-live.js` ; l'ancien
  chemin par page répond 404. ESW 1.15.0 partage aussi un seul registre de hooks entre
  les copies du client, et expose `window.ESW.registerHooks`. Vigie a retiré son
  contournement : `hooks.js` fait `import { registerHooks } from
  "/_live/assets/esw-live.js"`, comme dans la doc d'ESW.

## 46. Pas de chemin prévu pour une lib JS (Chart.js pour le graphique)

- **Vu (graphique de latence repris avec Chart.js, dans le hook `LatencyChart`) :**
  - Roost sert `Public/` tel quel. Il n'a ni `package.json`, ni bundler, ni import map ;
  - `roost new` télécharge Pico CSS depuis jsdelivr au moment de générer l'app, mais rien
    de pareil n'existe pour une lib ajoutée après ;
  - ni la doc d'ESW (`esw-hook="Chart"` en exemple) ni celle de Roost ne disent comment
    charger la lib qu'un hook utilise.
- **Contournement de Vigie :** `hooks.js` importe Chart.js depuis le CDN, à une version
  figée : `import Chart from "https://cdn.jsdelivr.net/npm/chart.js@4.5.0/auto/+esm"`.
  L'app dépend donc du CDN au chargement de la page, et ne marche plus hors ligne.
- **Attendu :** dans Phoenix, `npm install chart.js --prefix assets`, et esbuild met la lib
  dans `app.js`. Ou une copie dans `assets/vendor/`, comme `topbar.js`. Rails a
  `bin/importmap pin chart.js`.
- **Pistes :** une commande `roost js pin chart.js` qui télécharge le module dans
  `Public/vendor/` et l'ajoute à une import map du layout ; ou un guide « utiliser une lib
  dans un hook » qui montre le CDN et la copie locale.

## 47. Une route d'API publique en POST se heurte au CSRF de toute l'app

- **Vu (en préparant les heartbeats, dans le code de swift-roost 3.5.0) :** un cron
  signale qu'il a tourné avec `curl -X POST https://vigie/ping/<token>`, sans cookie ni
  jeton CSRF. Or :
  - `browserPlugs()` met `roost_csrfProtection()` dans les plugs de toute l'app, avant le
    routage, donc devant chaque route ;
  - `roost_csrfProtection(except:)` ne prend que des chemins exacts, et `/ping/<token>`
    change à chaque monitor ;
  - `browserPlugs()` ne transmet pas `except:` de toute façon.
- **Contournement de Vigie :** le ping est un `GET /ping/<token>`, comme healthchecks.io
  l'accepte aussi. Le CSRF ne vérifie pas un GET.
- **Attendu :** dans Phoenix, le CSRF vit dans le pipeline `:browser`. Les routes d'API
  passent par `pipe_through :api`, sans CSRF.
- **Pistes :** des plugs de navigateur par scope (`scope("/", through: browserPlugs())`
  documenté et soutenu), ou un `except:` qui accepte un préfixe ou un motif de route
  comme `/ping/:token`.
- **Statut : publié dans swift-roost 4.0.0** (pipelines par scope).

## 48. Pas de composant `select` pour les formulaires

- **Vu (type de monitor et période d'un heartbeat) :** Roost fournit `<.input>` et
  `<.textarea>`, mais rien pour un `<select>`. Vigie a écrit son propre `<.select>`, qui
  recopie le HTML de `<.input>` : le `label`, `aria-invalid`, le bloc `.field-errors`.
  Le `FieldPresentation` de Roost, qui fait ce travail, est interne.
- **Attendu :** dans Phoenix, `<.input type="select" field={@form[:kind]}
  options={[{"HTTP check", "http"}]} />` dans les core components générés.
- **Pistes :** un `<.select field= options= prompt= />` dans `FormComponents`, ou rendre
  `FieldPresentation` public pour qu'une app écrive ses propres champs.
- **Statut : publié dans swift-roost 4.0.0** (`<.select>`).

## 49. Ajouter à `Permitted` un champ non optionnel casse tous les formulaires qui ne l'envoient pas

- **Vu (`kind` ajouté aux champs permis, avec `DEFAULT 'http'` en base) :** chaque
  formulaire et chaque test qui n'envoyait pas `kind` a échoué sur
  `kind: can't be blank`, avant même la validation. Le décodage d'un formulaire exige
  chaque champ permis non optionnel ; la valeur par défaut de la colonne ne sert pas.
  Pareil pour `url` dans un formulaire de heartbeat qui ne l'affiche pas : il faut un
  champ caché vide.
- **Attendu :** dans Ecto, `cast/3` ignore un paramètre absent : le champ garde sa valeur
  par défaut ou stockée, et `validate_required` décide s'il manque.
- **Pistes :** dans un formulaire, traiter un champ absent comme non modifié et laisser
  `required` trancher, ou laisser la valeur par défaut du modèle s'appliquer à la
  création.
- **Statut : publié dans swift-roost 4.0.0** (`Permitted` partiel, avec `.partial`).

## 50. Le protocole `Channel` de Roost entre en conflit avec celui de SwiftNIO

- **Vu (lecture des certificats TLS avec SwiftNIO) :** un fichier qui importe `Roost` et
  `NIOCore` ne peut plus écrire `Channel` : « 'Channel' is ambiguous for type lookup ».
  Roost exporte un protocole `Channel`, celui des canaux temps réel, et NIO aussi, pour
  une connexion réseau. Une app Roost qui descend à NIO, Roost étant bâti dessus, le
  rencontre tout de suite.
- **Contournement de Vigie :** qualifier le type, `any NIOCore.Channel`, dans le test qui
  lance un serveur TLS local.
- **Attendu :** dans Phoenix, `Phoenix.Channel` est un module à part, sans conflit avec
  les bibliothèques réseau.
- **Pistes :** un nom moins générique (`RoostChannel`, `LiveChannel`), ou le documenter
  dans le guide des channels.
- **Statut : publié dans swift-roost 4.0.0** (`RoostChannel`).

## 51. Une colonne enum dans un `@Schema` exige une valeur par défaut inventée

- **Vu (rôle d'une adhésion, `enum Role: String, DatabaseValue`) :** `@Column var role: Role`
  ne compile pas : « missing argument for parameter 'from' in call », dans l'expansion de
  `@Schema`. La macro écrit un `init()` vide qui appelle `Role()` pour chaque colonne, et
  un enum n'a pas d'`init()` sans argument.
- **Contournement de Vigie :** `@Column var role: Role = .observer`, une valeur que le code
  remplace toujours avant l'insertion. Elle ne veut rien dire, et un oubli insérerait un
  observer en silence.
- **Attendu :** dans Ecto, `field :role, Ecto.Enum, values: [...]` vaut `nil` tant qu'on
  ne l'a pas fixé, et `validate_required` le signale.
- **Pistes :** que la macro utilise la valeur par défaut déclarée, ou à défaut le premier
  cas de `CaseIterable`, ou rende le modèle vide impossible à insérer sans ce champ.
- **Statut : corrigé sur `main` de Spectro, pas encore publié.** `@Column(required: true)` laisse un enum optionnel non fixé, et l'écriture le refuse s'il manque.

## 52. Le `topics` d'une page live est synchrone et ne voit ni l'état ni la base

- **Vu (monitors rattachés à une organisation) :** le topic de `/monitors` dépend de
  l'organisation courante. `topics(_:context:)` est synchrone et ne reçoit pas l'état
  monté : impossible d'y lire l'adhésion en base, ni de réutiliser ce que `mount` a trouvé.
- **Contournement de Vigie :** un plug `fetchCurrentOrganization()` garde l'organisation
  en session, en vérifiant à chaque requête qu'elle correspond encore à une adhésion
  active ; `topics` la lit sans requête.
- **Attendu :** dans Phoenix, `mount` s'abonne lui-même (`PubSub.subscribe` quand
  `connected?(socket)`), avec tout ce qu'il vient de charger.
- **Pistes :** un `topics` asynchrone qui reçoit l'état, ou un abonnement depuis `mount`.
- **Statut : publié dans swift-roost 4.1.0** : `topics` est asynchrone et part de l'état de `mount` (connected mount).

## 53. `LiveError.unauthorized` dans `mount` donne un 500 au premier affichage

- **Vu (session sans organisation) :** `mount` lève `LiveError.unauthorized`, et
  `GET /monitors` répond 500 « Internal error: unauthorized ». Pour un événement, la même
  erreur donne un 403 (`LiveRoute.failure`), mais `roost_httpError(for:)`, qui sert au
  rendu HTTP, ne connaît pas `LiveError`.
- **Attendu :** le même statut dans les deux cas : 403 pour `unauthorized`, 404 pour
  `notFound`. Dans Phoenix, un `mount` refuse avec `redirect` ou lève une erreur qui
  porte son statut (`plug_status`).
- **Pistes :** faire de `LiveError` un `HTTPErrorConvertible` avec la table de
  `LiveRoute.failure`.
- **Statut : publié dans swift-roost 4.1.0** : le premier rendu live donne 403 pour `unauthorized` et 404 pour `notFound`.

## 54. RoostTest ne sait pas envoyer un événement à une page live

- **Vu (tests des modales) :** pour tester qu'un `save` dans la modale enregistre puis
  appelle `LiveNavigation.patch`, j'ai d'abord posté l'événement sur
  `/monitors/_live/<id>/event`, comme le navigateur. Réponse : 409 `notConnected`. Un
  événement exige que le flux de la page soit ouvert, et `TestApp` attend la fin d'une
  réponse, alors que le flux ne finit jamais (c'est déjà ce que contourne
  `monitorsStreamStaysOpen`).
- **Autre voie, bouchée aussi :** la `LiveSession` d'ESW pilote une vue et renvoie la
  navigation dans `LiveUpdate.navigation`. Mais une `LivePage` lit sa connexion dans
  `LiveRequest.connection`, qui est interne à Roost : une session ouverte en test lève
  `unauthorized`. Appeler `handleEvent(_:state:conn:)` à la main ne montre pas la
  navigation, car `patch` est sans effet hors d'un gestionnaire.
- **Contournement :** une vue `Interactive` de quinze lignes dans
  `ModalTests.swift`, qui appelle les méthodes de la page avec une connexion fixe, et que
  `LiveSession` pilote.
- **Attendu :** un client live dans RoostTest, comme `Phoenix.LiveViewTest` :
  `let view = try await browser.live("/monitors?new")`, puis
  `try await view.submit("#new-monitor", ["name": "API"])`, qui renvoie le HTML et la
  navigation (`assert_patch`).
- **Statut : à signaler.**

## 55. `#live` refuse `\(...)`, que les fichiers `.hesw` acceptent

- **Vu :** dans `index.live.hesw`, `id={"delete-dialog-\(item.monitor.id)"}` compile. Le
  même attribut dans le `#live` d'un composant donne « Swift string interpolation
  (\(...)) is not allowed inside templates. Use {expression} instead. » Il faut calculer
  la chaîne dans une `let` avant le `#live`.
- **Attendu :** une seule règle pour les deux. Le message propose `{expression}`, ce qui
  ne fait pas une chaîne composée dans un attribut.
- **Statut : à signaler.**

## 56. `repo.transaction` change le type des erreurs levées dedans

- **Vu (journal d'audit) :** `MonitorsContext.update` passe dans une transaction pour
  écrire le monitor et son événement d'audit ensemble. La `ValidationErrors` levée par
  `Monitor.validate` en ressort en `SpectroError.transactionFailed`. La page live, qui
  attrape `ValidationErrors`, ne montre plus l'erreur du formulaire et lève une erreur. Un
  `notFound` levé dedans ne donnerait plus un 404.
- **Spectro le sait :** ses propres écritures déballent l'erreur avec une fonction privée
  (`unwrapped` dans `GenericDatabaseRepo`), « as without the transaction ». `savepoint(_:)`
  relance l'erreur telle quelle, mais seulement sur un `TransactionRepo`.
- **Contournement :** `Repo.atomically` dans `Contexts/Repo+Atomically.swift`, qui relance
  l'erreur d'origine.
- **Attendu :** comme `Ecto.Repo.transaction`, qui laisse passer une exception levée dans
  la fonction : `transaction` relance l'erreur de la closure telle quelle, et garde
  `transactionFailed` pour les échecs de la transaction elle-même (`COMMIT`, connexion).
- **Statut : à signaler.**

## 57. Le DSL de migration n'a ni `bigserial` ni `IDENTITY`

- **Vu :** la spec veut un `id bigserial` pour `audit_events`, pour que l'ordre des
  événements soit celui de leur écriture. `MigrationColumnType` n'a que `.integer` et
  `.bigint`, et aucun modificateur d'auto-incrément. Spectro gère pourtant bien la clé
  générée côté lecture : `insert` omet la clé primaire et relit celle que Postgres renvoie.
- **Contournement :** `table.column("id", .bigint).primaryKey()`, puis `ALTER TABLE ...
  ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY` dans un `SQL(up:down:)`.
- **Attendu :** `table.column("id", .bigint).primaryKey().identity()`, ou un type
  `.bigserial`, comme `:bigserial` et `:identity` dans les migrations Ecto.
- **Statut : à signaler.**

## 58. Les attributs d'un composant suivent l'ordre de sa signature Swift

- **Vu (page Organization) :** `<.input field={...} type="checkbox" label="External" />`
  donne « argument 'label' must precede argument 'type' ». Il faut écrire les attributs
  dans l'ordre des paramètres de `Input.render(field:label:type:id:...)`.
- **Attendu :** en HTML, l'ordre des attributs ne compte pas, et un composant Phoenix
  reçoit ses assigns dans une map. Le macro pourrait réordonner les arguments nommés
  d'après la signature, ou le message pourrait donner l'ordre attendu.
- **Statut : à signaler.**

## 59. Dans un `.esw`, `<%= %>` n'est pas évalué dans l'attribut d'un composant

- **Vu (page d'invitation) :** `<.form action="/invitations/<%= token %>" method="post">`
  compile sans rien dire. À la requête, `.form` refuse l'action avec « Form actions must
  be relative URLs or HTTP(S) URLs without whitespace… » : l'attribut semble lui arriver
  tel quel, `<%= token %>` compris. Il faut écrire `action={"/invitations/\(token)"}`,
  comme dans `layout.esw`. Le même `<%= %>` marche dans l'attribut d'une balise HTML
  ordinaire (`<a href="…<%= token %>">`).
- **Attendu :** une erreur de compilation pour un `<%=` dans l'attribut d'un composant,
  ou une évaluation comme pour les balises HTML. Ici, seule la validation de `.form` a
  révélé le problème : un composant qui ne valide pas son attribut rendrait le texte brut.
- **Statut : à signaler.**

## 60. `ResourceContext` exige `delete`, même quand le contrôleur ne la route pas

- **Vu (archivage des monitors) :** avec `@Resource(except: [.index, .show, .delete])`,
  aucune route ne supprime un monitor. Pourtant `MonitorsContext: ResourceContext` doit
  toujours déclarer `func delete(_ id: UUID) async throws`. Vigie en garde donc une qui
  ne fait que lever « Monitors are archived, not deleted » : du code mort, qu'un lecteur
  peut prendre pour une vraie suppression.
- **Attendu :** que le contexte n'ait à fournir que les méthodes des actions routées. Par
  exemple, des protocoles par action (`ListsResources`, `DeletesResources`…), ou une
  implémentation par défaut qui lève 405 quand `except:` exclut l'action.
- **Statut : à signaler.**

## 61. Un channel n'a pas de `Connection`, donc pas de `repo()`

- **Vu (présents de la war room) :** pour savoir si celui qui rejoint `incident:<id>` est
  membre de l'organisation de l'incident, `IncidentChannel.join` doit lire la base. Un
  channel ne reçoit qu'un `ChannelSocket`, sans `Connection`. Vigie passe donc le repo
  de la requête d'upgrade dans les assigns (`["repo": conn.repo()]` dans
  `authenticateSocket`), puis le récupère par un cast (`socket.assigns["repo"] as? any
  Repo`). Une faute de frappe dans la clé, ou un oubli dans `TestApp(assigns:)`, donne un
  refus de join au lieu d'une erreur de compilation.
- **Attendu :** les services de l'app sur le socket, comme sur une connexion
  (`socket.repo()`, `socket.pubSub`), ou des assigns typés par `AssignKey` comme ceux de
  `Connection`. Phoenix n'a pas ce problème : `Repo` est un module global.
- **Statut : à signaler.**

## 62. Le serveur ne peut pas retirer quelqu'un des présents

- **Vu (désactivation pendant que la salle est ouverte) :** la page live de la personne
  désactivée affiche « Access removed » à la diffusion suivante. Son avatar, lui, reste
  dans la liste des présents jusqu'à ce qu'elle ferme l'onglet. `Presence.untrack`
  demande le `ChannelSocket` de la personne, que seul son propre channel possède. Rien ne
  permet de fermer les sockets d'un utilisateur depuis une page live ou un contexte.
- **Attendu :** un moyen de déconnecter les sockets d'un utilisateur, comme dans Phoenix
  (`Endpoint.broadcast("users_socket:" <> id, "disconnect", %{})` avec un `id/1` sur le
  socket), ou un `Presence.untrack(topic:key:)` qui passe par le registre.
- **Statut : à signaler.**

## 63. RoostTest ne lit pas une réponse envoyée par `sendChunked`

- **Vu (export CSV du journal d'audit) :** l'export envoie les lignes page par page avec
  `conn.sendChunked`, pour qu'un long journal ne tienne jamais en mémoire en entier.
  `TestApp` et `TestBrowser` lèvent alors « This response body requires a streaming
  transport; use an HTTP integration test ». RoostTest n'a pourtant pas de test HTTP
  d'intégration, et un corps `.stream` revient vide. Les tests de Vigie appellent donc
  le contrôleur directement et exécutent eux-mêmes le producteur avec un
  `ResponseBodyWriter` qui garde les octets, sans le pipeline ni les plugs.
- **Attendu :** que `TestApp` exécute le producteur et rende le corps entier. Une réponse
  finie se lit comme une réponse en mémoire, comme `Phoenix.ConnTest` le fait pour
  `send_chunked`.
- **Statut : en cours (Roost 4.3).**

## 64. Pas d'aide pour faire télécharger un fichier

- **Vu (post-mortem en Markdown, rapports en CSV) :** pour qu'un navigateur télécharge
  le fichier, il faut écrire soi-même l'en-tête `Content-Disposition: attachment;
  filename="…"`. HTTPTypes n'a pas de constante pour lui, et rien n'encode un nom de
  fichier non ASCII. Vigie a écrit `conn.download(_:filename:contentType:)` et ne donne
  que des noms réduits à `[a-z0-9-]`.
- **Attendu :** un équivalent de `send_download/3` de Phoenix, qui pose l'en-tête et
  encode le nom (RFC 6266, `filename*=UTF-8''…`). Il pourrait aussi accepter un
  producteur pour les gros fichiers.
- **Statut : en cours (Roost 4.3).**

## 65. `conn.jobs` plante l'app quand il n'y a pas de file

- **Vu (réglage de l'escalade, sur la page Organisation) :** changer le délai doit
  donner un job aux incidents qui attendent. Les tests de la page live construisent une
  `Connection` sans file, et `conn.jobs` appelle alors `fatalError("No job queue
  configured")`, ce qui tue tout le processus de test. Vigie lit donc
  `conn[JobQueueKey.self]`, qui est optionnel.
- **Attendu :** un accesseur optionnel documenté, ou une erreur qu'on peut attraper
  plutôt qu'un plantage.
- **Statut : en cours (Roost 4.3).**

## 66. Rien pour faire passer le temps sur un job différé

- **Vu (escalade) :** `push(_:parameters:options: JobOptions(delay:))` marche bien, et
  `InMemoryJobQueue(runInline: false).pending(_:)` montre le délai demandé. Mais
  rien ne lance les jobs arrivés à échéance après une durée donnée. Et dans `TestApp`,
  la file exécute un job différé tout de suite, pendant le `push`. Pour tester l'heure
  à laquelle l'escalade part, Vigie appelle `Escalation.escalate(_:now:…)` en lui
  passant l'heure voulue, sans passer par le job.
- **Attendu :** une horloge de test, comme Oban.Testing (`perform_job`, ou
  `drain_queue(with_scheduled: true)`). Par exemple `queue.runDue(after: .seconds(900))`,
  qui exécute les jobs arrivés à échéance et laisse les autres en attente.
- **Statut : à signaler.**

## 67. `App routes` n'affiche ni le contrôleur ni l'action

- **Vu (14/12, découpage du routeur en `appRoutes()` et `publicRoutes()`) :** pour
  vérifier que rien n'avait bougé, j'ai comparé la sortie de `Vigie routes` avant et
  après. Elle ne contient que la méthode et le chemin. La liste était identique, mais
  une route qui pointerait vers une autre action aurait donné la même sortie.
- **Attendu :** comme `mix phx.routes`, une colonne `Controller.action`, ou `live` pour
  une page live et `closure` pour un handler inline. Roost connaît déjà ces noms, car il
  les écrit dans les logs de requête.
- **Correction (session Roost) :** ces informations existent déjà.
  - `Vigie routes --format json`, ou `roost routes --format json`, donne pour chaque
    route `handler`, `controller` et `action`, plus `page` pour une route live.
  - `roost routes` dans un terminal affiche aussi cette colonne.
  - Seule la table en texte brut (`Vigie routes`, ou `roost routes` derrière un pipe) se
    limite à `METHOD  PATH`, et c'est voulu : roost-cli, dans sa version publiée, lit ces
    lignes avec une regex stricte, et une troisième colonne casserait
    `roost routes <filtre> | …`.
  - Avec le JSON, les 5 anciennes closures pointent bien vers
    `OrganizationController.create` et `.select`, `HealthController.show`,
    `UptimeController.ping` et `.badge`. Les autres routes n'ont pas changé.

  Le vrai manque est donc que ce JSON est peu connu.
- **Statut : rien à corriger côté Roost pour l'instant.** Ajouter la colonne à la table en
  texte brut est une décision à prendre, à cause de roost-cli.

## 68. Spectro ne compare pas une colonne optionnelle

- **Vu (14/12, status page) :** la page montre les incidents résolus depuis 14 jours, et
  la requête naturelle est `$0.closedAt >= since`. Elle ne compile pas, car `>=`, `>`,
  `.after(_:)` et `.before(_:)` exigent `V: Comparable` ou `V == Date`, et `Date?` n'est
  ni l'un ni l'autre. On ne peut écrire que `isNull()` ou `isNotNull()`. Vigie filtre donc
  sur `startedAt`, qui n'est pas optionnel, en remontant 90 jours de plus, puis trie en
  mémoire. `Reports` avait déjà dû filtrer `closedAt` en mémoire.
- **Attendu :** les comparaisons sur `QueryField<V?>` quand `V` est comparable. En SQL,
  `closed_at >= $1` écarte déjà les NULL, il n'y a rien à inventer. Ecto accepte
  `c.closed_at >= ^since` sur un champ nullable.
- **Statut : à signaler (Spectro).**

## 69. Un `Email` ne porte pas d'en-têtes

- **Vu (14/12, abonnements à la status page) :** chaque mail de mise à jour contient un
  lien de désabonnement dans le texte. Gmail et Yahoo demandent aussi, pour les envois en
  nombre, l'en-tête `List-Unsubscribe` (et `List-Unsubscribe-Post` pour le
  désabonnement en un clic, RFC 8058). `Email` n'a que `to`, `from`, `subject`, `body`,
  `isHTML` et `attachments` : pas de `Reply-To`, pas de `List-Unsubscribe`, pas d'en-tête
  libre. Vigie se contente du lien dans le texte.
- **Attendu :** `headers: [String: String]` sur `Email`, que les adaptateurs SMTP et
  Mailpit transmettent, comme `Swoosh.Email.header/3`.
- **Statut : en cours (Roost 4.3).**

## 70. `browserPlugs()` ne laisse pas de place à une API

- **Vu (14/12, API REST) :** la doc de `browserPlugs()` dit « use a separate pipeline
  for a bearer-only API ». Mais son propre exemple, comme `roost new`, la met dans
  `App.plugs`, qui tourne avant le routeur pour toutes les requêtes. Un `POST /api/v1/…`
  avec un token, sans cookie ni jeton CSRF, reçoit donc un 403. `roost_csrfProtection`
  prend un `except:` de chemins exacts, et rien pour un préfixe comme `/api/`.
  `skipJSON: true` ne suffit pas non plus : un `DELETE` sans corps n'a pas de
  `Content-Type`. Vigie a donc réécrit `browserPlugs()` à la main (`API.browserPlugs()`) :
  même `bodyParser` de 1 Mio, même `methodOverride`, même flash, et un CSRF qui ignore
  `/api/`. Si Roost change ce que fait `browserPlugs()`, Vigie ne suivra pas.
- **Attendu :** `browserPlugs(except: ["/api/"])` par préfixe. Ou bien que `roost new`
  mette le CSRF dans un pipeline `:browser` sur les scopes, comme Phoenix (`pipe_through
  :browser` d'un côté, `:api` de l'autre).
- **Statut : en cours (Roost 4.3).**

## 71. Les erreurs d'une API sortent en HTML ou sans message

- **Vu (14/12, API REST) :** le format d'une erreur dépend de l'en-tête `Accept`. Trois
  cas posent problème :
  - curl envoie `Accept: */*`, que `prefersHTML` lit comme du HTML : un 404 lancé par un
    contrôleur d'API renvoie la page d'erreur HTML ;
  - en JSON, hors développement, Roost ne garde que le nom du statut : `{"error": "Not
    Found"}` au lieu de « No monitor here ». C'est voulu pour les erreurs internes, mais
    le message d'un `NexusHTTPError` est écrit pour le client ;
  - un chemin qu'aucune route ne couvre (`/api/v1/nope`) reçoit un 404 sans corps ni
    `Content-Type`, même quand le client demande du JSON. Ce 404 ne passe pas par la page
    d'erreur.

  Vigie force donc `Accept: application/json` sous `/api/`, enveloppe chaque action
  dans `conn.api { … }` qui écrit ses propres erreurs, et ajoute en dernier des routes
  `/api/*` vers un 404 JSON.
- **Attendu :** une façon de dire « ce scope parle JSON », comme `plug :accepts,
  ["json"]` dans Phoenix, qui fixe le format des erreurs et du 404 du routeur. Et un
  moyen de marquer le message d'une erreur comme destiné au client.
- **Statut : en cours (Roost 4.3).**

## 72. Le JSON d'une API perd ses clés vides et coupe mal les chiffres

- **Vu (14/12, script `scripts/api-check.py`) :** `conn.json(…, encoder:)` passe par
  `JSONEncoder` de Foundation, et deux de ses défauts se voient dans une API :
  - un `Encodable` synthétisé omet la clé d'un optionnel à `nil` : sans incident ouvert,
    `open_incident_id` disparaît au lieu de valoir `null` ;
  - `.convertToSnakeCase` ne coupe pas avant un chiffre : `uptime24h` reste `uptime24h`.
    Le test de Vigie lisait la même clé fautive, donc il passait : c'est le script, qui
    lit la clé documentée `uptime_24h`, qui l'a vu.

  Vigie ajoute un property wrapper `@Nullable` qui écrit `null`, et des `CodingKeys` pour
  `uptime_24h`.
- **Attendu :** un encodeur JSON d'API fourni par Roost, avec des clés en snake_case,
  les dates en ISO 8601 et les `nil` écrits `null`, pour qu'une API Roost ait des clés
  stables sans réglage. Ce n'est pas un bug de Roost : c'est un réglage que chaque API
  refait.
- **Statut : en cours (Roost 4.3).**

## 73. Un hook ne peut pas retenir un lien `esw-patch`

- **Vu (14/12, secret d'un token) :** la fenêtre du secret doit rester ouverte une fois si
  on la ferme sans avoir copié. Le lien Done et la croix sont des `esw-patch`, qu'ESW
  traite dans un écouteur de clic sur la racine live, sans regarder `defaultPrevented`.
  Le hook `TokenSecret` écoute donc en phase de capture sur le `<dialog>`, et appelle
  `preventDefault()` et `stopPropagation()`. Il porte aussi `esw-ignore`, sinon un rendu
  du serveur effacerait l'avertissement et les libellés qu'il a changés.
- **Attendu :** qu'ESW ignore un clic déjà `defaultPrevented`, comme il le fait pour la
  navigation (`navigateLink`), ou un `esw-confirm` qu'un hook puisse activer. Le
  `esw-confirm` actuel passe par `window.confirm`, toujours, et ne couvre pas Échap.
- **Statut : à signaler.**

## 74. En test, un job qui se relance avec un délai tourne en boucle

- **Vu (14/12, check après une maintenance) :** juste après une fenêtre, un check qui
  échoue relance `CheckMonitorJob` 20 s plus tard, tant que le site n'a pas eu 2 minutes
  pour redémarrer. En test, la file `InMemoryJobQueue(runInline: true)` exécute le job
  dans le `push`, sans attendre son délai. La relance a donc tourné en boucle, sur des
  pings refusés, jusqu'à ce que les 2 minutes passent vraiment. La suite est passée de 52 s
  à 191 s, sans un test en échec.
- **Contourné :** un nombre de relances (6) au lieu d'une durée, porté par le paramètre
  du job.
- **Attendu :** que `runInline` refuse un job qui se pousse lui-même avec un délai, ou le
  garde dans `pending(_:)` au lieu de le lancer. Au minimum, la doc de `runInline` devrait
  dire que le délai est ignoré.
- **Statut : à signaler.**

## 75. `page(size:page:)` ne garde pas la page dans les bornes

- **Vu (14/12, pagination) :** `Query.page(size:page:)` de Spectro calcule `OFFSET
  (page - 1) * size` sans regarder `page`. Un `?page=0` venu d'une URL donne un `OFFSET`
  négatif, que PostgreSQL refuse : une erreur 500 au lieu de la page 1. Un `?page=9`
  sur 5 pages rend une page vide, ce qu'une API veut, mais pas une liste à l'écran, qui
  doit montrer la dernière. Pour ramener la page dans les bornes, il faut le total
  avant l'`OFFSET`, que `page` compte mais ne laisse pas utiliser.
- **Contourné :** `Query.paginate(_:size:clamped:)` dans Vigie, qui compte, borne, puis
  lit la page. Le composant `Pager` (Précédent, Suivant, « 26–50 of 120 ») est écrit
  aussi dans l'app.
- **Attendu :** que `page` refuse une page inférieure à 1 avec une erreur claire, et
  propose de borner (`page(size:page:clamped:)`). Un composant de pagination ESW, avec
  `aria-disabled` et les liens `esw-patch`, servirait à toutes les listes.
- **Statut : à signaler.**

## 76. Un patch live referme un `<details>` que le lecteur a ouvert

- **Vu (14/12, revue UI) :** le client ESW passe le nouveau HTML à idiomorph, qui recopie
  les attributs du serveur. Le serveur n'écrit jamais `open` sur un `<details>` : celui
  que le lecteur a ouvert se referme au patch suivant. La section « Archived » de la
  liste des moniteurs se refermait donc à chaque check, toutes les minutes, et les
  alertes repliées du war room à chaque nouvelle entrée du fil. Le client garde déjà
  `open` sur un `<dialog>` modal, mais pas sur un `<details>`.
- **Contourné :** un hook `KeepOpen` retient l'état que le lecteur a choisi (clic sur le
  `<summary>`) et le rétablit sur l'événement `toggle`.
- **Attendu :** que le client garde `open` sur un `<details>`, ou un attribut pour dire
  quels attributs le client possède. Phoenix LiveView 1.1 a ajouté
  `JS.ignore_attributes(["open"])` pour ce cas.
- **Statut : à signaler.**

## 77. La suite de tests dépasse les connexions de PostgreSQL

- **Vu (14/12, 150 tests) :** `withTestDatabase` crée un `SpectroClient`, donc un pool, par
  test, et Swift Testing lance les tests en parallèle. La suite dépasse les 100
  connexions par défaut de PostgreSQL : 5 à 10 tests pris au hasard échouent sur
  « sorry, too many clients already ». Relancés seuls, ils passent.
- **Contourné :** relancer les tests en échec, ou toute la suite avec
  `swift test --no-parallel` (155 tests en 97 s, le 14/12).
- **Attendu :** un pool partagé par la suite (le bac à sable par transaction isole déjà
  les tests), ou un plafond de connexions en test. Au minimum, un message qui dit
  d'augmenter `max_connections` ou de limiter le parallélisme.
- **Statut : à signaler.**

## 78. Rien de live dans le layout

- **Vu (14/12, refonte « Incident command ») :** le bandeau « Now » s'affiche en haut
  de chaque page de l'app : ce qui est down, qui l'a, quand Vigie prévient les admins.
  Il doit se mettre à jour seul. Mais une page live ne rend que son contenu, et
  `RoostApp.layout` est un rendu statique. `LiveRoute.render` enveloppe toujours la
  page dans le layout et n'a pas d'API publique pour rendre une vue live à part.
  Chaque `LivePage` n'a aussi qu'un type `Info` : abonner les cinq pages de l'app au
  bandeau aurait demandé de fusionner leurs événements. Phoenix a
  `live_render(@socket, RailLive, sticky: true)` pour ce cas : une vue live dans le
  layout, qui survit à la navigation.
- **Contourné :** le layout rend le bandeau depuis un plug (`fetchNowRail()`), et un
  flux SSE, `GET /rail/stream`, le rend de nouveau quand un incident change. Le flux
  s'abonne au PubSub brut sur le sujet `rail:<org>`. Une quarantaine de lignes de JS
  ouvrent un `EventSource` par onglet, remplacent le bandeau et font avancer ses
  chronos.
- **Attendu :** une vue live « collante » rendue par le layout (`<.live_render
  view={RailLive} sticky />`), ou au minimum un rendu public d'une vue live hors de
  sa page.
- **Statut : à signaler.**

## 79. Un événement SSE ne peut pas contenir de saut de ligne

- **Vu (14/12, bandeau « Now ») :** `ServerSentEvent.wireBytes` écrit
  `data: \(data)` sur une seule ligne. Un `data` qui contient un `\n`, comme du HTML
  rendu par un template, donne des lignes sans `data:`. Le navigateur les ignore : le
  client ne reçoit que la première ligne, sans erreur.
- **Contourné :** `RailController.render` remet le HTML sur une ligne avant de
  l'envoyer.
- **Attendu :** que `wireBytes` découpe `data` en autant de lignes `data:` qu'il a de
  lignes, comme le veut la spec. Le navigateur les recolle avec des `\n`.
- **Statut : publié dans Nexus 3.5.1** : les deux API SSE gardent les lignes de `data` (LF, CRLF ou CR).

## 80. Un test ne peut pas écouter les événements d'une page live

- **Vu (14/12, liste des moniteurs) :** quand Vigie alerte les admins, la liste doit
  se relire pour dire « Admins alerted ». Le test veut vérifier que l'escalade envoie
  bien un `MonitorEvent` sur `monitors:<org>`. Mais `PubSub.broadcast(_:to:)` ne
  publie pas sur ce sujet : il publie sur un sujet unique et interne, `roost.live`,
  avec le vrai sujet dans la charge. `subscribe("monitors:<org>")` ne reçoit donc
  rien, sans erreur.
- **Contourné :** le test s'abonne à `"roost.live"` écrit en dur et filtre sur
  `payload["topic"]`.
- **Attendu :** que `subscribe` reçoive aussi les diffusions typées de son sujet, ou
  un `subscribe(_:as: MonitorEvent.self)` public qui les décode.
- **Statut : à signaler.**

## 81. Une base de démo ne peut pas passer par le code de l'app

- **Vu (14/12, démo pour le README) :** il fallait une commande qui remplisse une base
  réaliste : des gens, des monitors, un mois d'incidents. Deux voies, bouchées toutes
  les deux :
  - les seeds de Roost (`Seeds/dev.sql`, que lance `roost db setup`) sont du SQL brut.
    Ils ne passent ni par les contextes, ni par les jobs, ni par `Auth.hashPassword` ;
  - une app ne peut pas ajouter sa propre commande. `RoostApp.main()` ne connaît que
    `migrate`, `db` et `routes`, et une app qui redéfinit `main()` ne peut plus appeler
    celui de Roost.
- **Contourné :** `Seeds/dev.sql`, écrit par `scripts/demo_seed.py`. Le hash du mot de passe de démo
  a été calculé une fois et collé dans le fichier. `DemoSeedTests` charge le fichier dans
  la base de test, se connecte avec ce mot de passe et ouvre chaque page, pour que le
  seed suive le schéma. Comme le SQL ne pousse aucun job, l'escalade de l'incident de
  démo n'aurait jamais eu lieu. Ce trou a révélé un vrai défaut : rien ne rattrapait un
  job d'escalade perdu. Vigie a maintenant un balayage chaque minute
  (`EscalateOverdueIncidentsJob`).
- **Attendu :** dans Phoenix, `priv/repo/seeds.exs` est un script Elixir lancé par
  `mix run`, qui appelle les contextes de l'app. Pour Roost, un seed en Swift
  (`func seed(_ repo: any Repo, env: Environment)` sur `RoostApp`, lancé par
  `roost db seed`), ou des commandes déclarées par l'app (`var commands`).
- **Statut : à signaler.**

## 82. Dans un `.esw`, `<%= %>` dans l'attribut d'un composant n'est pas interpolé

- **Vu (14/12, mot de passe oublié) :** le formulaire du nouveau mot de passe poste vers
  `/auth/reset/<token>`. Écrit `<.form action="/auth/reset/<%= token %>" …>`, il compile ;
  c'est au rendu que la page échoue, avec « Form actions must be relative URLs… » :
  le composant a reçu le texte `<%= token %>` tel quel.
- **Contourné :** `action={"/auth/reset/\(token)"}`, la seule forme qu'un attribut de
  composant comprend.
- **Attendu :** une erreur à la compilation du template (« use {expr} in a component
  attribute »), ou l'interpolation, comme dans un attribut HTML ordinaire du même fichier.
- **Statut : à signaler.**

## 83. Une case à cocher ne passe pas par un événement live

- **Vu (14/12, status page) :** « Show on the status page » est un booléen. La case à
  cocher n'envoie rien quand elle est décochée, et FRICTIONS #49 veut que chaque champ
  permis arrive. Le remède HTML habituel, un `hidden` du même nom avant la case, envoie
  deux valeurs quand elle est cochée. Or un événement live donne `[String: [String]]`,
  et les pages lisent `compactMapValues(\.first)` : la valeur du `hidden` gagne, la case
  ne coche jamais rien.
- **Contourné :** deux boutons radio, « Show it » et « Keep it internal », et une colonne
  `on_status_page` nullable (`nil` vaut « affiché »), pour qu'un formulaire qui l'omet ne
  change rien.
- **Attendu :** que `FormValues` décode un `Bool` depuis `["false", "true"]` en prenant la
  dernière valeur, comme Phoenix (`checkbox/3` émet le `hidden` puis la case, et Plug
  garde la dernière), ou un composant `<.checkbox>` qui s'en charge.
- **Statut : en cours (Roost 4.3).**

## 84. Pas de recherche texte sur une colonne nullable

- **Vu (15/12, recherche dans le journal d'audit) :** Spectro offre `iContains`,
  `ilike` et leurs cousins sur `QueryField<String>` seulement. La raison d'un événement
  (`reason: String?`) et le nom public d'un moniteur (`publicName: String?`) n'ont pas
  ces méthodes, et il n'existe pas de `where(sql:)` pour écrire `reason ILIKE ?`
  soi-même : `QueryCondition` n'a pas d'initialiseur public. `orderBy(sql:)` existe, lui.
- **Contourné :** la recherche du journal lit l'auteur, l'action et les détails, pas la
  raison ; celle des moniteurs lit le nom et l'adresse, pas le nom public. La page le dit
  (« not the reasons given »).
- **Attendu :** les mêmes méthodes sur `QueryField<String?>` (un `NULL` ne correspond
  jamais, comme en SQL), ou un `where(sql:)` lié comme `orderBy(sql:)`.
- **Statut : à signaler.**

## 85. Construire une URL que `LiveLocation` relit à l'identique

- **Vu (15/12, filtres dans l'URL) :** la liste des moniteurs met sa recherche dans
  `?q=`. `URLComponents` encode les espaces mais laisse le `+` tel quel ; or
  `LiveLocation` lit un `+` comme une espace, à la manière des formulaires. Une
  recherche « a+b » revenait en « a b » après un `LiveNavigation.patch`.
- **Contourné :** un petit `URLQuery` dans Vigie, qui encode tout sauf les caractères
  non réservés (`A-Z a-z 0-9 - . _ ~`).
- **Attendu :** un constructeur d'URL dans Roost qui s'accorde avec `LiveLocation`
  (`LiveLocation(path:query:)`, ou `Roost.path("/monitors", query: [...])`), comme le
  `~p"/monitors?#{params}"` de Phoenix qui encode les paramètres.
- **Statut : à signaler.**

## 86. Impossible de tester une route absente en production avec `TestApp`

- **Vu (15/12, page `/dev/texts`) :** la page des SMS simulés n'existe pas en production,
  grâce à un `if Roost.env != .prod` dans `appRoutes()`. Pour vérifier qu'elle renvoie 404
  en production, le réflexe est de lancer `TestApp` sous `Roost.$environmentOverride`
  fixé à `.prod`. Mais `TestApp` force `.test` à son initialisation : la page répond 200
  et le test ne prouve rien.
- **Contourné :** le test construit `appRoutes()` sous `environmentOverride(.prod)` et
  vérifie qu'aucun `Route.path` ne commence par `/dev/`. Il teste la table des routes, pas
  une vraie requête.
- **Attendu :** un `TestApp(environment: .prod)` qui garde l'environnement demandé, ou que
  `TestApp` respecte un `environmentOverride` déjà fixé.
- **Statut : en cours (Roost 4.3).**

## 87. `rateLimit` répond à un formulaire HTML par une page de texte brut

- **Vu (15/12, `POST /account/phone`) :** l'envoi d'un code par SMS est limité à 5 par
  heure et par compte avec `rateLimit(max:windowSeconds:by: .custom { … })`, posé sur la
  seule route par un `scope`. Au sixième envoi, le navigateur affiche une page blanche
  avec « Too many codes. Try again in an hour. » en texte brut : pas de layout, pas de
  flash, pas de retour au formulaire. Hors JSON, `RateLimitPlug` ne fait que
  `responseBody = .string(message)` puis arrête la requête.
- **Contourné :** rien. Le test vérifie le 429 et le message. Pour un formulaire, il
  faudrait réécrire la limite à la main dans le contrôleur.
- **Attendu :** un moyen de choisir la réponse au refus, par exemple
  `rateLimit(…, onLimit: { conn, retryAfter in conn.putFlash(.error, …).redirect(to: …) })`,
  ou par défaut une page d'erreur rendue dans le layout de l'app, comme les autres
  erreurs HTTP.
- **Statut : à signaler.**

## 88. Les attributs d'un composant ESW doivent suivre l'ordre de ses paramètres

- **Vu (16/12, fenêtre du canal d'astreinte) :** `<.input field={…} label="Webhook URL"
  type="url" placeholder="https://…" hint="…" />` ne compile pas : « argument 'hint' must
  precede argument 'placeholder' ». ESW passe les attributs tels quels comme arguments
  nommés de la fonction Swift du composant, dans l'ordre où le template les écrit. En
  HTML, l'ordre des attributs n'a jamais compté.
- **Contourné :** remettre les attributs dans l'ordre de la déclaration du composant, qu'il
  faut aller lire.
- **Attendu :** que le générateur range les attributs dans l'ordre des paramètres avant
  d'écrire l'appel. L'erreur actuelle désigne au moins la bonne ligne du template.
- **Statut : à signaler.**

## 89. Pas d'aide pour chiffrer une valeur en base avec la clé de l'app

- **Vu (16/12, Twilio par organisation) :** le token Twilio d'une organisation doit être
  gardé chiffré en base. Roost scelle déjà son cookie de session en AES-256-GCM avec une
  clé dérivée de `ROOST_SECRET_KEY_BASE`, mais rien de public ne permet de sceller autre
  chose avec cette clé. En développement, la clé vient même de `.build/roost-session-key`,
  que l'app ne devrait pas aller lire.
- **Contourné :** `Outbound/Sealed.swift` refait la dérivation (HKDF-SHA256, un label par
  usage) et le scellement avec swift-crypto, et prend une base fixe hors production
  quand la variable manque.
- **Attendu :** un `Roost.seal(_:purpose:)` / `Roost.open(_:purpose:)` sur la même clé que
  les sessions, dans tous les environnements, et idéalement un type de colonne
  `@Sealed var token: String?` qui s'en sert tout seul.
- **Statut : à signaler.**

## 23. Pas d'équivalent des routes vérifiées (`~p`)

- **Vu :** Vigie contient 29 chemins écrits en dur, dans des `redirect(to: "/...")`, des
  `href` et des `action`. Une faute de frappe ou une route renommée donne un 404 à
  l'exécution, alors que l'app est compilée.
- **Pourquoi `~p` ne se transpose pas tel quel :**
  - une macro Swift ne voit que le code sur lequel elle est posée, pas `routes` dans
    `App.swift` ;
  - les routes sont construites à l'exécution par le result builder.

  Un `#p("/monitors/\(id)")` ne peut donc pas vérifier le chemin contre le routeur.
- **Piste dans l'esprit de Swift, des routes typées :**
  - un `enum` de routes, déclaré une fois, dont Roost tire le routeur **et** les chemins :
    `redirect(to: .monitor(id))`, `href={Route.monitor(m.id)}` ;
  - un lien vers une route qui n'existe pas ne compile pas, ce qui est plus strict que
    l'avertissement de `~p` ;
  - une macro sur l'enum peut vérifier que `:id` correspond à une valeur associée,
    puisque c'est le même nœud de syntaxe ;
  - prior art : swift-url-routing (Point-Free).

  Étape intermédiaire moins chère : un helper RoostTest (ou `roost routes --check`) qui
  vérifie que chaque chemin connu correspond à une route.
- **Correction :** ce helper existe déjà dans RoostTest 2.6.0, sous le nom
  `app.unroutedLinks(in:)`. Il vérifie les liens `<a>`, les actions de formulaire (avec
  `_method`) et le `Location` d'une réponse. Le test de bout en bout de Vigie s'en sert
  sur chaque page visitée, et les 29 chemins sont tous servis par une route. Le problème
  est donc qu'il est trop peu connu : ni `gen auth` ni `gen live` n'écrivent de test qui
  l'utilise.

# Ce qui marche bien

- **Page live générée par `roost gen live` :** liste, création et suppression sont
  instantanées, sans rechargement. Retour de l'utilisateur : « ça marche très bien le
  live ».
- **Jobs PostgreSQL et cron :** un job planifié chaque minute qui `push` un job par
  moniteur a marché du premier coup. La file a créé son schéma `swift_jobs` seule, et
  `Changes<Monitor>` a écrit les statuts, `nil` compris. Retour de l'utilisateur :
  « ça marche nickel ».
- **Broadcast vers les pages live (`live()` + `handleInfo`) :** une fois sur `main`, le
  statut change sans rechargement dans toutes les fenêtres ouvertes du même compte.
- **Mail SMTP (`SMTPDelivery` vers Mailpit) :** marche du premier coup. Deux comptes,
  chacun avec son moniteur sur la même URL, reçoivent chacun leur mail « test is up ».
- **Page live publique (`live("/status/:id", ...)`) :** marche pour un visiteur
  anonyme, avec un paramètre de chemin. Le broadcast déjà émis par le job met à jour
  les deux pages, `/monitors` et `/status/:id`, sans changer le job. Retour de
  l'utilisateur : « ça marche grave ».
- **Tests (`withTestRollback`, `TestDelivery`) :** le test de la logique d'alerte a
  attrapé un vrai bug pendant le refactor (le mailer injecté était ignoré), puis il est
  passé au vert.
- **`TestApp(Vigie.self, repository: repo)` sur une page live :** le test de
  `/status/:id` rend la page live publique dans la transaction du test, et une erreur
  `NexusHTTPError(.notFound)` levée dans `mount` devient bien un 404. Les 5 tests
  (validation, isolation entre users, page publique, alertes mail, accueil) passent en
  0,08 s.
- **`@Resource` + `ResourceContext` + `ScopedRepo` :** le contrôleur généré
  (une centaine de lignes) devient une dizaine. Le même context sert le contrôleur HTML
  et la page live, et chaque requête est limitée au user connecté par construction
  (`insert` pose le propriétaire, la ligne d'un autre donne un 404). Marche du premier
  coup. Retour de l'utilisateur : « superbe abstraction, l'idée du scoped context
  c'est très très cool ».
- **Historique des checks :** une table `checks` générée par `gen schema`, une requête
  Spectro (`.in(ids) && createdAt >= date`) et des barres SVG rendues dans un `.hesw`.
  La page publique ajoute une barre par minute, sans recharger, et calcule l'uptime
  (96,6 % lors du test, avec une coupure du serveur surveillé). Les mails de passage
  down puis up arrivent dans Mailpit pour les deux comptes. Une fois les frictions 15 et
  16 contournées, tout a marché du premier coup. Retour de l'utilisateur : « tout
  fonctionne ».
- **Test de bout en bout (`TestBrowser`, `triggerScheduled`, `unroutedLinks`) :** un seul
  test de 4 s couvre tout le parcours :
  - inscription par le vrai formulaire, avec CSRF et cookie de session ;
  - création d'un moniteur ;
  - lancement du job cron, qui pingue pour de vrai ;
  - page publique vue par un anonyme ;
  - un second compte qui reçoit 404 sur le moniteur d'Ada ;
  - suppression, avec ses checks en cascade, puis déconnexion.

  Chaque page visitée ne pointe que vers des routes qui existent. Les 8 tests de Vigie
  passent.
- **Jobs différés (`JobOptions(delay:)`) :** l'escalade d'un incident que personne ne
  prend tient en un `push` avec un délai, poussé quand l'incident s'ouvre. Le job
  vérifie tout de nouveau quand il tourne : s'il arrive trop tôt ou trop tard, il ne
  fait rien. Il n'a donc fallu ni table de rappels ni cron qui parcourt les incidents.
  `pending(_:)` montre le délai, ce qui rend le test simple.
- **Routeur découpé et `@Controller` (14/12) :** `App.swift` ne garde que les
  frontières (`authRoutes()`, `appRoutes()` derrière `requireAuth()`, `publicRoutes()`).
  Les cinq closures inline sont devenues trois contrôleurs `@Controller`, qui reprennent
  leur corps sans changement, avec `conn` implicite et sans `enum Action` écrit à la
  main. Les 42 routes sont restées les mêmes, dans le même ordre, et les tests sont
  passés du premier coup.
- **Limite de débit et bearer (14/12, API REST) :** `rateLimit(max:windowSeconds:by:
  .custom { … })` a suffi pour compter par token. Il pose `X-RateLimit-*` et
  `Retry-After`, et renvoie un 429 en JSON. Les compteurs vivent dans le store de l'app,
  donc partagés entre instances avec Valkey. `conn.bearerToken` et `conn.decode(as:)`
  ont fait le reste : l'API tient en deux contrôleurs, sans dépendance de plus.
- **`JobContext(repository:queue:mailer:)` public (14/12) :** un test lance
  `CheckMonitorJob().execute(parameters:context:)` à la main, avec une file qui n'exécute
  rien, puis lit `pending(_:)` : le check de confirmation, son délai de 20 s et son
  paramètre se vérifient sans attendre ni boucler (voir #74).
- **Champs par key path (`form[\Monitor.name]`) et `Permitted<Monitor>` :** plus de
  struct `CreateMonitorInput` à tenir à jour ; renommer une propriété casse la
  compilation du template au lieu de vider le champ.
- **Une seule entrée pour les SMS entrants (16/12) :** `OnCallContext.reply(from:body:)`
  reçoit la réponse « 1 » ; la page `/dev/texts` l'appelle, et un fournisseur réel
  appellera la même fonction depuis son webhook. Les sept tests de la réponse passent par
  elle, sans navigateur sauf un.
