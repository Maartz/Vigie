# Astreinte : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Mode d'exécution choisi par l'utilisateur : le pairing « comme avant ».**
> - Claude vérifie chaque étape dans sa copie de travail (base `vigie_scratch`), puis
>   donne le code exact.
> - L'utilisateur tape le Swift, les migrations, les templates ESW et le JS.
> - Claude écrit le CSS, les tests (gardés dans le scratch jusqu'à ce que l'étape soit
>   finie), la graine de démo et FRICTIONS.md, puis lance les tests.

**But :** une rotation dit qui est d'astreinte. Cette personne seule reçoit la page, par
SMS et par mail, et la prend en répondant « 1 ». Au bout du délai d'escalade, tous les
responders et les admins sont prévenus.

**Architecture :**
- **Qui est d'astreinte** se calcule à la volée, sans table de créneaux.
  `OnCallSchedule` (pure) lit la règle de la rotation et `OnCallSchedule.resolve` (pure) y
  applique les remplacements.
- **Une seule façade pour le domaine, `OnCallContext`** (`Contexts/OnCall/`). Les pages,
  les jobs, `UptimeContext`, `Escalation` et la page de dev n'appellent qu'elle. Le reste du
  dossier (`OnCallSchedule`, ses remplacements, `Texts`) est son fonctionnement interne.
- **Les SMS** passent par `TextSender`. `OutboxTexts` les écrit dans `text_messages`,
  et `/dev/texts` les montre.
- **La page** entre dans la file existante `monitor_alerts`, avec une colonne `channel`.
  La table `pages` relie un numéro à l'incident pour lequel il a été appelé.

**Stack :** swift-roost 4.2.0 (Spectro, ESW, pages live), PostgreSQL, Swift 6 strict,
Swift Testing et RoostTest.

**Spec :** `docs/superpowers/specs/2026-12-15-astreinte-design.md`.

## Contraintes globales

- **Roost 4.2.0** (publié le 15/12) : `Package.swift` dit `from: "4.2.0"`, sans
  `ROOST_FRAMEWORK_PATH`.
- **E.164 :** `^\+[1-9][0-9]{7,14}$`, après avoir retiré espaces, points, tirets et
  parenthèses, et remplacé `00` en tête par `+`.
- **Le code de confirmation :** 6 chiffres, haché avec `Auth.sha256Hex`, 10 minutes,
  5 essais, 5 codes par heure et par compte.
- **Les SMS :** ASCII seulement, accents retirés, nom de moniteur coupé à 40 caractères.
- **Éligible à l'astreinte :** membre actif, responder ou admin, avec un numéro confirmé.
- **La relève** suit l'heure locale du fuseau de la rotation (`Europe/Paris` par défaut).
- **`/dev/texts`** n'est monté que si `Roost.env` vaut dev ou test.
- **Chaque changement** de rotation ou de remplacement écrit un événement d'audit dans sa
  transaction :
  - `on_call.rotation_saved` et `on_call.rotation_removed` ;
  - `on_call.cover_added` et `on_call.cover_removed`.
- **Les textes exacts** (messages d'erreur, SMS, flux) sont ceux de la spec.

## Points à surveiller

1. **Une personne d'astreinte désactivée, passée observer ou sans numéro.** La page doit
   repartir vers tous les responders, et le flux le dire (test
   `unreachableOnCallFallsBackToResponders`, tâche 6).
2. **Deux personnes qui répondent « 1 ».** La seconde apprend qui l'a déjà, sans rien
   prendre (test `secondReplySaysWhoHasIt`, tâche 7).
3. **Le changement d'heure.** Une relève à 09:00 reste à 09:00 locales, et le créneau dure
   23 ou 25 heures (test `handoffKeepsLocalTimeAcrossDST`, tâche 3).
4. **Les heures d'un remplacement.** Elles se lisent dans le fuseau de la rotation, pas en
   UTC (test `coverTimesReadInRotationZone`, tâche 5).
5. **Un nom de moniteur accentué ou long.** Le SMS reste en ASCII et sous 160 caractères
   hors lien (test `textsAreASCIIAndShort`, tâche 6).

---

### Tâche 1 : les SMS simulés — fait (15/12, 183 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Migrations/<ts>_create_text_messages.swift`, `Sources/Vigie/Models/TextMessage.swift`, `Sources/Vigie/Contexts/OnCall/Texts.swift`, `Sources/Vigie/Controllers/DevTextsController.swift`, `Sources/Vigie/Views/dev/DevTextsView.swift`, `Sources/Vigie/Views/dev/texts.esw`
- Modifier : `Sources/Vigie/Routes/AppRoutes.swift`, `Public/css/vigie.css` (Claude)
- Tests : `Tests/VigieTests/OnCallTests.swift`

**Interfaces :**
- Produit :
  - `TextMessage` (`text_messages` : `id: UUID`, `direction: Direction` (`out`/`in`), `phone: String`, `body: String`, `createdAt: Date`) ;
  - `protocol TextSender: Sendable { func send(to phone: String, body: String) async throws }` ;
  - `struct OutboxTexts: TextSender { let repo: any Repo }` ;
  - `enum Texts { static func sender(repo: any Repo) -> any TextSender }`, qui renvoie `OutboxTexts` ;
  - `Texts.ascii(_ text: String) -> String` ;
  - `GET /dev/texts` et `POST /dev/texts/reply` (`phone`, `body`). Pour l'instant, la réponse s'enregistre seulement en `in`.

- [x] **Étape 1 : les tests**
  - `outboxKeepsTexts` : `send(to: "+33612345678", body: "Hi")` laisse une ligne `out` avec ce numéro et ce texte.
  - `textsBecomeASCII` : `Texts.ascii("Léa’s café — prod…") == "Lea's cafe - prod..."`, et `"漢"` devient `"?"`.
  - `devTextsPage` : la page montre le SMS envoyé ; `POST /dev/texts/reply` laisse une ligne `in`, puis redirige vers `/dev/texts`.
- [x] **Étape 2 : vérifier qu'ils échouent** (`swift build --build-tests` : `TextMessage` n'existe pas).
- [x] **Étape 3 : la migration et le modèle** (tapés).
- [x] **Étape 4 : `Texts.swift`** (tapé). `ascii` : `folding(options: .diacriticInsensitive)`, puis une table pour `’ “ ” — – …`, puis `?` pour le reste hors ASCII.
- [x] **Étape 5 : le contrôleur, la vue et les routes** (tapés), sous `Roost.env != .prod`. Le CSS est de Claude.
- [x] **Étape 6 : les tests passent**, et la suite entière aussi.

### Tâche 2 : le numéro de téléphone — fait (15/12, 190 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Migrations/<ts>_add_phone_to_users.swift`, `Sources/Vigie/Models/PhoneCode.swift`, `Sources/Vigie/Contexts/Accounts/PhonesContext.swift`
- Modifier : `Sources/Vigie/Models/User.swift`, `Sources/Vigie/Controllers/AccountController.swift`, `Sources/Vigie/Views/auth/account.esw`, `Sources/Vigie/Views/auth/AccountView.swift`, `Sources/Vigie/Routes/AppRoutes.swift`
- Tests : `Tests/VigieTests/PhoneTests.swift`

**Interfaces :**
- Utilise : `Texts.sender(repo:)`.
- Produit :
  - `users.phone: String?` et `users.phone_confirmed_at: Date?` ; `phone` est unique quand il n'est pas nul ;
  - `PhoneCode` (`phone_codes` : `userId` unique, `phone`, `hashedCode`, `expiresAt`, `attempts`, `createdAt`) ;
  - `enum PhoneNumber { static func normalized(_ raw: String) -> String? }` ;
  - `struct PhonesContext { let repo: any Repo }`, avec :
    - `sendCode(to raw: String, for user: User, now: Date = .now) async throws` ;
    - `confirm(_ code: String, for user: User, now: Date = .now) async throws` ;
    - `remove(for user: User) async throws` ;
    - `pending(for user: User, now: Date = .now) async throws -> PhoneCode?`, le code en route tant qu'il n'a pas expiré ;
    - les erreurs de champ portent sur `phone` et `code` ;
    - l'essai est compté avant la comparaison, en une requête (`UPDATE … WHERE attempts < 5 RETURNING id`) : deux essais simultanés ne peuvent pas avoir tous deux le cinquième ;
  - `POST /account/phone` (avec `rateLimit` : 5 par heure et par compte), `POST /account/phone/confirm` et `POST /account/phone/remove`.

- [x] **Étape 1 : les tests**
  - `phoneNumbersNormalize` :
    - `"+33 6 12 34 56 78"` → `"+33612345678"` ;
    - `"0033 6.12.34.56.78"` → `"+33612345678"` ;
    - `"+1 (415) 555-0100"` → `"+14155550100"` ;
    - `"06 12 34 56 78"` → nil ;
    - `"+0612345678"` → nil ;
    - `"+33 6 12"` → nil.
  - `phoneConfirmedByCode` : le code est lu dans le SMS de l'outbox ; `confirm` pose `phone` et `phoneConfirmedAt`, et efface `phone_codes`.
  - `phoneCodeRefusals` :
    - un mauvais code → `That code is wrong` ;
    - après 5 essais, même le bon → `Too many tries. Ask for a new code` ;
    - à `now + 11 min` → `That code has expired. Ask for a new one`.
  - `newCodeReplacesOld` : seul le second code marche.
  - `phoneBelongsToOneAccount` : le numéro d'Ada, demandé par Rex → `This number belongs to another account`.
  - `accountPagePhone` (navigateur de test) : saisir, confirmer, puis voir le numéro sur `/account` ; le retirer.
  - `phoneCodesRateLimited` : le sixième `POST /account/phone` de l'heure répond 429 `Too many codes. Try again in an hour.`, et seuls 5 SMS sont partis.
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : la migration et les modèles** (tapés).
- [x] **Étape 4 : `PhoneNumber` et `PhonesContext`** (tapés).
- [x] **Étape 5 : le contrôleur, les routes et la section de `/account`** (tapés).
- [x] **Étape 6 : les tests passent**, et la suite entière aussi.

### Tâche 3 : le calcul de la rotation — fait (15/12, 196 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Contexts/OnCall/OnCallSchedule.swift`
- Tests : `Tests/VigieTests/OnCallScheduleTests.swift` (sans base)

**Interfaces :**
- Produit :
  ```swift
  struct OnCallSchedule: Sendable, Equatable {
      enum Cadence: String, DatabaseValue, CaseIterable, Codable { case weekly, daily }
      struct Shift: Sendable, Equatable { let member: UUID; let start: Date; let end: Date }
      var cadence: Cadence
      var weekday: Int?        // celui de Calendar : 1 = dimanche ; nil si daily
      var minute: Int          // minutes après minuit, 0..<1440
      var timeZone: TimeZone
      var startsAt: Date       // une relève, où members[0] commence
      var members: [UUID]
      func shift(at: Date) -> Shift?
      func shifts(from: Date, count: Int) -> [Shift]
      func lastHandoff(atOrBefore: Date) -> Date
      static func anchored(cadence: Cadence, weekday: Int?, minute: Int, timeZone: TimeZone,
                           members: [UUID], keeping current: UUID?, now: Date) -> OnCallSchedule
  }
  ```
- Le calcul passe par un `Calendar` grégorien dans `timeZone`. On compte les jours entre
  deux relèves, que l'on divise par 1 ou 7, et l'indice se prend modulo `members.count`.

- [x] **Étape 1 : les tests**
  - `weeklyRotationTurns` : lundi 09:00 Paris, `[rex, sam, lea]`. Mardi, c'est Rex ; le lundi suivant à 09:00, Sam ; à 08:59, encore Rex.
  - `dailyRotationTurns` : trois jours de suite donnent Rex, Sam, Léa, puis Rex.
  - `handoffKeepsLocalTimeAcrossDST` : chaque jour à 09:00 Paris ; le créneau qui commence le 27/03/2027 finit le 28/03 à 07:00Z, et dure 23 h.
  - `editingKeepsWhoIsOnCall` : Sam est d'astreinte ; `anchored(..., members: [lea, sam, max], keeping: sam, now:)` donne Sam maintenant, puis Max.
  - `removedMemberHandsToFirst` : `keeping: rex`, absent de la nouvelle liste, donne `members[0]` maintenant.
  - `emptyRotationHasNobody` : `shift(at:)` vaut nil.
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : `OnCallSchedule`** (tapé).
- [x] **Étape 4 : les tests passent.**

### Tâche 4 : la rotation enregistrée et l'onglet On-call — fait (16/12, 202 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Migrations/<ts>_create_rotations.swift`, `Sources/Vigie/Models/Rotation.swift` (avec `RotationMember`), `Sources/Vigie/Contexts/OnCall/OnCallContext.swift`
- Modifier :
  - `Sources/Vigie/Views/organization/OrganizationTabs.swift` (`.escalation` devient `.onCall`, `/organization/on-call`) ;
  - `Sources/Vigie/Routes/AppRoutes.swift`, `Sources/Vigie/Live/OrganizationLive.swift` ;
  - `Sources/Vigie/Views/organization/OrganizationView.swift`, `organization.live.hesw`, `OrganizationModal.swift` ;
  - `Sources/Vigie/Contexts/Audit/AuditLog.swift` (les noms des actions), `Audit/AuditFilter.swift` (le préfixe `on_call.` dans Organization).
- Tests : `Tests/VigieTests/OnCallTests.swift`, et la mise à jour de `EscalationTests` et `FilterTests` pour le nouveau chemin.

**Interfaces :**
- Utilise : `OnCallSchedule`, `Member`, `AuditLog`.
- Produit :
  - `Rotation` (`rotations` : `organizationId` unique, `cadence`, `weekday`, `minute`, `timeZone`, `startsAt`, `updatedAt`) et `RotationMember` (`rotationId`, `userId`, `position`, uniques par rotation) ;
  - la façade du domaine, sur le modèle de `MonitorsContext` :
    `struct OnCallContext: Sendable { let organizationId: UUID; let member: Member?; let repo: any Repo }`,
    plus `init(member: Member, repo: any Repo)`. Un job la crée avec `member: nil`. Les
    fonctions réservées aux admins refusent sans membre. Pour cette tâche :
    - `schedule() async throws -> OnCallSchedule?` ;
    - `save(cadence:weekday:minute:timeZone:members: [UUID], now:) async throws` (admins seulement, par la nouvelle permission `manageOnCall` ; erreur `members` : `Rex needs a confirmed phone number to be on call`) ;
    - `removeRotation() async throws` ;
    - `eligible() async throws -> [Teammate]`.
  - Dans la modale `?rotation`, chaque membre éligible a un menu « Not on call / 1 / 2 / … ». Deux fois le même rang → `Give each person a different place`.

- [x] **Étape 1 : les tests**
  - `rotationSavedByAdminsOnly` : un responder reçoit un refus ; l'admin enregistre, et l'audit a `on_call.rotation_saved`.
  - `rotationNeedsConfirmedPhones`.
  - `onCallTabShowsWhoIsOnCall` (page live, comme les autres onglets) : `/organization/on-call` montre « On call now », « Rex Alvarez », « until » et « Next ».
  - `rotationModalPlacesPeople` : deux personnes au même rang, personne d'astreinte, l'enregistrement, puis la suppression.
  - `rotationEditKeepsWhoIsOnCall` : on enregistre, on attend un créneau, on réordonne ; la même personne reste d'astreinte.
  - On met à jour les tests qui visaient `/organization/escalation`.
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : la migration et les modèles** (tapés).
- [x] **Étape 4 : `OnCallContext`** (tapé).
- [x] **Étape 5 : l'onglet, la modale et les événements** (tapés). Le CSS est de Claude.
- [x] **Étape 6 : les tests passent**, et la suite entière aussi.

### Tâche 5 : les remplacements — fait par Claude (16/12, 210 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Migrations/<ts>_create_on_call_covers.swift`, `Sources/Vigie/Models/OnCallCover.swift`, `Sources/Vigie/Contexts/OnCall/OnCallSchedule+Covers.swift`
- Modifier : `Contexts/OnCall/OnCallContext.swift`, la vue et le template de l'organisation, `OrganizationModal.swift`
- Tests : `Tests/VigieTests/OnCallTests.swift` et `OnCallScheduleTests.swift`

**Interfaces :**
- Produit :
  - `OnCallCover` (`on_call_covers` : `organizationId`, `userId`, `startsAt`, `endsAt` (contrainte `ends_at > starts_at`), `createdBy`, `createdAt`) ;
  - dans `OnCallSchedule+Covers.swift`, pur, une extension de `OnCallSchedule` :
    - `struct Now: Sendable, Equatable { let user: UUID; let until: Date; let cover: UUID? }` ;
    - `func resolve(covers: [OnCallCover], at: Date) -> Now?`. Sans rotation, l'appelant a
      un `OnCallSchedule?` nil, donc personne. Le remplacement le plus récent qui contient `at` gagne, et `until` est sa fin. Sinon, c'est le créneau, et `until` est le plus tôt entre la fin du créneau et le début du prochain remplacement.
  - Dans `OnCallContext` :
    - `now(at: Date = .now) async throws -> OnCallSchedule.Now?` ;
    - `cover(by user: UUID, from: Date, to: Date) async throws` ;
    - `removeCover(_ id: UUID) async throws` ;
    - `covers(from: Date) async throws -> [OnCallCover]` ;
  - Dans la modale `?cover`, les champs `datetime-local` se lisent dans le fuseau de la rotation.

- [x] **Étape 1 : les tests**
  - `coverTakesOver` et `latestCoverWins` (purs, avec `OnCallSchedule.resolve`).
  - `untilStopsAtNextCover` (pur).
  - `respondersCoverOnlyThemselves`.
  - `coverRemovedByAuthorCovererOrAdmin`.
  - `coverNeedsEndAfterStart` : `End after the start`.
  - `coverTimesReadInRotationZone` : `2030-12-17T18:00` à Paris donne `17:00Z` (une date future, pour que le test ne vieillisse pas).
  - `onCallTabShowsCover` : « covering for Rex Alvarez ».
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : la migration, le modèle et `OnCallSchedule.resolve`** (tapés).
- [x] **Étape 4 : les fonctions de `OnCallContext`, la modale et la liste des remplacements** (tapées).
- [x] **Étape 5 : les tests passent**, et la suite entière aussi.

### Tâche 6 : la page et l'escalade — fait par Claude (16/12, 217 tests)

**Fichiers :**
- Créer : `Sources/Vigie/Migrations/<ts>_add_paging.swift`, `Sources/Vigie/Models/Page.swift`
- Modifier :
  - `Sources/Vigie/Models/MonitorAlert.swift` (`channel`, `userId` ; `enqueue` ; `deliverPending`) ;
  - `Contexts/OnCall/OnCallContext.swift` (`paging`) ;
  - `Contexts/Monitoring/UptimeContext.swift`, `Contexts/Incidents/Escalation.swift` ;
  - `Models/IncidentEntry.swift` (`takenByText`) ;
  - `Views/monitors/MonitorRow.swift`, `Views/incidents/incident.live.hesw` et la vue du rail (« Paged Rex Alvarez »).
- Tests : `Tests/VigieTests/PagingTests.swift`

**Interfaces :**
- Utilise : `OnCallContext.now`, `Texts.sender`, `Texts.ascii`.
- Produit :
  - la migration :
    - `monitor_alerts.channel` (`email`/`webhook`/`sms`, par défaut `email`, et les lignes sans sujet passent en `webhook`) ;
    - `monitor_alerts.user_id` ;
    - la table `pages` (`incidentId`, `userId`, `phone`, `createdAt`) ;
    - `taken_by_text` dans `incident_entries_kind_check` ;
  - dans `OnCallContext` : `enum Paging { case onCall(User), everyone(unreachable: User?) }` et `func paging(at: Date) async throws -> Paging`. `UptimeContext` et `Escalation` la créent avec `member: nil` et le `tx` de leur transaction ;
  - `MonitorAlert.enqueue(..., texts: [(user: UUID, phone: String)] = [], textBody: String? = nil)` ;
  - `deliverPending` : pour `sms`, il envoie par `Texts.sender(repo: tx)`, insère une `Page` si l'alerte a un incident, et écrit l'entrée `alert_delivered` « Texted Rex Alvarez at +33… ».

- [x] **Étape 1 : les tests**
  - `incidentPagesWhoIsOnCall` : seul Rex reçoit le mail, l'outbox a son SMS « Reply 1 to take it », le flux a « Texted » et `pages` a une ligne.
  - `recoveryMailsOnCallAndAssignee` : pas de SMS.
  - `unreachableOnCallFallsBackToResponders` : Rex désactivé ; tous les responders reçoivent le mail, et le flux a `can't be paged`.
  - `escalationWithRotationAlertsEveryone` : responders et admins par mail, et un SMS à chaque numéro confirmé.
  - `textsAreASCIIAndShort` : moniteur « Café — paiements très longs à n'en plus finir » ; le corps est ASCII, et fait au plus 160 caractères sans le lien.
  - Les tests d'escalade existants passent sans changement (pas de rotation).
  - `noRotationNoText` et `railSaysWhoWasPaged`.
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : la migration, `Page` et `MonitorAlert`** (tapés).
- [x] **Étape 4 : `OnCallContext.paging`, puis `UptimeContext` et `Escalation`** (tapés).
- [x] **Étape 5 : « Paged … » dans le rail, la liste et la war room** (tapés). Le CSS est de Claude.
- [x] **Étape 6 : les tests passent**, et la suite entière aussi.

### Tâche 6 bis : la frise et le canal — fait par Claude (16/12, 221 tests)

Ajoutée après un retour UX : on doit voir d'un coup d'œil qui est d'astreinte sur les jours qui viennent.

- `OnCallTimeline` (pur) : 14 jours depuis minuit dans le fuseau de la rotation, une ligne par membre de la rotation (même vide), puis les personnes qui ne font que remplacer ; les remplacements sont hachurés ; une ligne rouge marque maintenant. Sur mobile, et pour les lecteurs d'écran, les mêmes jours en mots. La ligne « Next » disparaît.
- La page des moniteurs dit « On call: X until … » (`OnCallContext.headline`).
- Le canal : `organizations.on_call_webhook_url` et `on_call_announced_user_id` (migration `add_on_call_channel`). Un admin le règle depuis `?channel` (https seulement, on n'affiche que l'hôte, audit `on_call.channel_changed`). Le canal reçoit les remplacements ajoutés ou retirés, et chaque relève via `AnnounceHandoffsJob` (chaque minute, verrou sur la ligne de l'organisation, une seule annonce par relève). Il ne reçoit ni les pages ni l'escalade.
- Tests : `timelineRowsAndDays`, `channelSetByAdmins`, `channelHearsHandoffsAndCovers`, `monitorsPageSaysWhoIsOnCall`.

### Tâche 7 : répondre « 1 » — fait par Claude (16/12, 229 tests)

**Fichiers :**
- Modifier : `Contexts/OnCall/OnCallContext.swift`, `Contexts/Incidents/IncidentsContext.swift` (`take(_:onlyIfNobodyHasIt:byText:)`), `Contexts/Incidents/IncidentLog.swift` et le rendu du flux, `Controllers/DevTextsController.swift`
- Tests : `Tests/VigieTests/PagingTests.swift`

**Interfaces :**
- Utilise : `Page`, `Member.of(_:in:repo:)`, `IncidentsContext.take`.
- Produit : dans `OnCallContext`, `static func reply(from phone: String, body: String, now: Date = .now, repo: any Repo) async throws`. Elle est statique parce qu'un SMS entrant ne dit pas son organisation : `reply` la retrouve par la `Page`. Elle enregistre le SMS entrant, agit, et répond par `Texts.sender`.

- [ ] **Étape 1 : les tests**
  - `replyOneTakes` : Rex a l'incident, le flux dit « took it by text », et le SMS « you have the … incident ».
  - `secondReplySaysWhoHasIt` : `Vigie: Rex Alvarez has it already.`
  - `replyWhenOverSaysSo`.
  - `otherReplyExplains`.
  - `unknownNumberGetsNothing` et `oldPageIgnored` (25 h) : aucun SMS sortant.
  - `devReplyTakes` (navigateur) : répondre « 1 » depuis `/dev/texts`.
- [ ] **Étape 2 : vérifier qu'ils échouent.**
- [ ] **Étape 3 : `take(byText:)` et l'entrée `taken_by_text`** (tapés).
- [ ] **Étape 4 : `OnCallContext.reply` et son branchement dans la page de dev** (tapés).
- [ ] **Étape 5 : les tests passent**, et la suite entière aussi.

Fait : `IncidentEntry.Kind.takenByText` (« Took the incident by text. »), `take(_:onlyIfNobodyHasIt:byText:)`, `OnCallContext.reply(from:body:now:repo:)` et son branchement dans `DevTextsController.reply`. Tests en plus : `formerResponderGetsNothing` ; `unknownNumberGetsNothing` et `oldPageIgnored` sont réunis dans `unknownOrOldGetsNothing`. Une personne qui n'est plus responder ni admin ne reçoit pas de réponse, comme un numéro inconnu.

Le texte de l'escalade dit maintenant qui elle prévient : « every responder and admin » avec une rotation, sur la page de l'incident et dans l'onglet On-call ; « Escalates at » et « Escalated » sur la ligne du moniteur et le rail (`escalationCopySaysEveryone`).

### Tâche 8 : la démo et la doc (Claude)

- [ ] `Seeds/dev.sql` :
  - les numéros confirmés de Rex, Sam, Léa et Max ;
  - la rotation hebdomadaire, avec Rex d'astreinte ;
  - Sam pour Rex une nuit ;
  - une `page` et le SMS de l'incident Payments webhooks.
- [ ] Mettre à jour `DemoSeedTests`.
- [ ] Le README (fonctions, captures), FRICTIONS si quelque chose a coincé, et une section « Fait » dans ce plan.
- [ ] La suite entière dans le scratch, puis dans le dépôt.
