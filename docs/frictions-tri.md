# Tri des frictions « à signaler » (14 décembre 2026)

Ce tri couvre les 30 frictions de `FRICTIONS.md` encore marquées « à signaler » :
les n°51 à 66 et 68 à 81. Le détail de chacune est dans `FRICTIONS.md`. Ici, il s'agit
seulement de choisir ce qui part dans Roost, et dans quel ordre.

Taille estimée :

- **S** : moins d'une demi-journée, sans changer d'API publique.
- **M** : une journée environ, ou une petite API à ajouter.
- **L** : un vrai chantier, avec une API à concevoir avant d'écrire le code.

Pour chaque friction, « Retire dans Vigie » dit quel contournement disparaîtrait une fois
la friction corrigée.

## 1. Des bugs, à corriger en premier

Ce sont des comportements faux : un 500, un plantage, une donnée perdue ou un état qui
saute. Tous sont de taille S. La plupart tiennent en un lot pour swift-roost, plus un
pour Spectro et un pour le client ESW.

| N° | Où | Taille | Ce qu'il faut faire | Retire dans Vigie |
|----|----|--------|---------------------|-------------------|
| 53 | swift-roost (live) | S | `LiveError` devient `HTTPErrorConvertible` : 403 pour `unauthorized`, 404 pour `notFound`, comme `LiveRoute.failure`. Aujourd'hui, le premier affichage répond 500. | rien : c'est le statut HTTP qui devient juste |
| 65 | swift-roost (jobs) | S | `conn.jobs` ne fait plus `fatalError` : il lève une erreur, ou un accesseur optionnel documenté est ajouté. | la lecture de `conn[JobQueueKey.self]` |
| 79 | swift-roost (SSE) | S | `ServerSentEvent.wireBytes` découpe `data` en autant de lignes `data:` qu'il a de lignes, comme le veut la spec. Aujourd'hui, tout est perdu après le premier `\n`. | la mise sur une ligne dans `RailController.render` |
| 56 | Spectro | S | `transaction` relance l'erreur de la closure telle quelle et garde `transactionFailed` pour `COMMIT` et la connexion. Spectro sait déjà le faire (`unwrapped`). | `Repo.atomically` |
| 75 | Spectro | S | `page(size:page:)` refuse une page inférieure à 1 avec une erreur claire au lieu d'envoyer un `OFFSET` négatif (500). Une option `clamped:` ramène la page dans les bornes. | `Query.paginate(_:size:clamped:)` |
| 74 | swift-roost (jobs, test) | S | `InMemoryJobQueue(runInline: true)` laisse dans `pending` un job poussé avec un délai au lieu de le lancer tout de suite. À défaut, la doc le dit. | le compteur de relances de `CheckMonitorJob` |
| 76 | client ESW | S | Le client garde `open` sur un `<details>`, comme il le fait déjà pour un `<dialog>`, ou propose un attribut pour les attributs que le client possède. | le hook `KeepOpen` |
| 73 | client ESW | S | Un clic `defaultPrevented` n'est plus traité comme un `esw-patch`, comme pour `navigateLink`. | la capture et le `stopPropagation` du hook `TokenSecret` |

## 2. Des manques, avec peu de surface d'API

Ce sont de petits ajouts sans conception à faire : l'équivalent Phoenix ou Ecto montre
déjà la forme.

| N° | Où | Taille | Ce qu'il faut faire | Retire dans Vigie |
|----|----|--------|---------------------|-------------------|
| 68 | Spectro | S | Les comparaisons (`>=`, `>`, `.after`, `.before`) acceptent aussi `QueryField<V?>`. En SQL, `NULL` est déjà écarté. | le filtre en mémoire de la status page et de `Reports` |
| 57 | Spectro (migrations) | S | Ajouter `.identity()` (ou `.bigserial`) dans le DSL de migration. | le `SQL(up:down:)` d'`audit_events` |
| 64 | swift-roost | S | Ajouter `conn.download(_:filename:contentType:)`, avec un nom encodé selon la RFC 6266 (`filename*=UTF-8''…`). | l'helper de Vigie et ses noms réduits à `[a-z0-9-]` |
| 69 | swift-roost (mail) | S | Ajouter `headers` à `Email`, et le faire passer par les adaptateurs SMTP et Mailpit. | rien, mais `List-Unsubscribe` devient possible |
| 72 | swift-roost | S | Fournir un encodeur JSON pour les API : clés en snake_case, coupure avant un chiffre, dates ISO 8601, `nil` écrit `null`. | `@Nullable` et les `CodingKeys` faits main |
| 70 | swift-roost | S | Ajouter `browserPlugs(except: ["/api/"])` par préfixe. La version propre (pipelines `:browser` et `:api`) relève du n°71. | `API.browserPlugs()` réécrit à la main |
| 80 | swift-roost (PubSub) | S | Ajouter `subscribe(_:as: MonitorEvent.self)` public, qui reçoit les diffusions typées d'un sujet. | l'abonnement à `"roost.live"` écrit en dur dans les tests |
| 60 | swift-roost (`@Resource`) | S | Pour une action exclue par `except:`, fournir une implémentation par défaut qui répond 405. Des protocoles par action seraient mieux, mais coûtent plus cher. | le `delete` mort de `MonitorsContext` |
| 51 | Spectro (`@Schema`) | M | Pour un enum, la macro utilise la valeur par défaut déclarée. Sinon, le modèle vide refuse l'insertion tant que le champ manque. | `role: Role = .observer`, une valeur inventée |
| 59 | ESW (compilateur) | S | Un `<%= %>` dans l'attribut d'un composant devient une erreur de compilation, ou est évalué. Aujourd'hui, il passe tel quel. | rien, mais le piège disparaît |
| 55 | ESW (`#live`) | S | Accepter `\(...)` dans `#live` comme dans `.hesw`. À défaut, le message d'erreur montre la `let` à écrire. | les `let` posées avant chaque `#live` |
| 58 | ESW (composants) | M | La macro réordonne les attributs nommés d'après la signature. À défaut, le message donne l'ordre attendu. | rien, mais l'ordre des attributs ne compte plus |
| 81 | swift-roost (seeds, CLI) | M | Ajouter un seed en Swift qui passe par les contextes de l'app (`seed(_:env:)` sur `RoostApp`, lancé par `roost db seed`), ou des commandes déclarées par l'app. | le hash collé dans `Seeds/dev.sql`, et le script qui génère le fichier |
| 77 | RoostTest / Spectro | M | En test, un pool partagé par toute la suite (le bac à sable par transaction isole déjà les tests). Au minimum, un message qui parle de `max_connections`. | `--no-parallel` |

## 3. Les chantiers, à concevoir d'abord

Chacun demande une API nouvelle. Ils sont classés par ce qu'ils rapporteraient à une
app Roost, pas seulement à Vigie.

| N° | Où | Taille | Le chantier | Pourquoi il compte |
|----|----|--------|-------------|--------------------|
| 54 | RoostTest | L | Un client de test pour les pages live, comme `Phoenix.LiveViewTest` : `browser.live("/monitors?new")`, puis `view.submit(...)` et `view.click(...)`, qui renvoient le HTML et la navigation. | C'est le plus gros manque pour tester une app Roost. Vigie s'en sort avec `connect(...)` et une vue `Interactive` faite main. |
| 66 | swift-roost (jobs, test) | M | Une horloge de test pour les jobs différés : `queue.runDue(after: .seconds(900))`, comme `drain_queue(with_scheduled: true)` dans Oban. | L'heure de l'escalade se teste aujourd'hui sans passer par le job. |
| 63 | RoostTest | M | `TestApp` exécute le producteur de `sendChunked` et rend le corps entier. | L'export CSV se teste sans les plugs. |
| 71 | swift-roost (routeur) | L | Une façon de dire « ce scope parle JSON » (`accepts(["json"])`) : les erreurs et le 404 du routeur sortent en JSON, et une erreur peut porter un message destiné au client. À faire avec la version propre du n°70. | Chaque API Roost refait `conn.api { … }`. |
| 52 | swift-roost (live) | M | L'abonnement d'une page live se fait depuis `mount`, ou `topics` devient asynchrone et reçoit l'état monté. | Aujourd'hui, un sujet qui dépend de la base passe par la session. |
| 78 | swift-roost + ESW | L | Une vue live « collante » rendue par le layout et qui survit à la navigation (`live_render(..., sticky: true)`). | Le bandeau « Now » de Vigie tient sur un flux SSE et environ 40 lignes de JS faits main. |
| 61 | swift-roost (channels) | M | Les services de l'app sur le socket d'un channel (`socket.repo()`), ou des assigns typés par `AssignKey`. | Le repo passe aujourd'hui par un cast sur une clé en texte. |
| 62 | swift-roost (presence) | M | Déconnecter les sockets d'un utilisateur, ou `Presence.untrack(topic:key:)` par le registre. | Quelqu'un de désactivé reste parmi les présents jusqu'à ce qu'il ferme l'onglet. |

## Ordre proposé

1. **Un lot de bugs** (n°53, 65, 79, 56, 75, 74, 76, 73) : environ deux jours en tout,
   pour trois dépôts (swift-roost, Spectro, client ESW). Chaque correctif retire un
   contournement de Vigie, ce qui prouve qu'il marche.
2. **Les petits manques** de la section 2, en commençant par ceux qui touchent toute app
   Roost : 68, 64, 72, 70, puis 80.
3. **Le client de test live (n°54)**, avec l'horloge des jobs (n°66) dans la foulée. C'est
   le chantier qui change le plus le quotidien.
4. **Le scope JSON (n°71)**, si les API comptent pour Roost.
5. **La vue collante (n°78)**, le plus gros chantier, à ouvrir quand une deuxième app
   en aura besoin.
