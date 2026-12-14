# Organisations et droits : plan d'implémentation (partie 1 sur 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Mode d'exécution choisi par l'utilisateur : le pairing « comme d'hab ».**
> - Claude vérifie chaque étape sur sa copie de travail (base `vigie_scratch`), puis donne le code exact.
> - L'utilisateur le tape.
> - Claude lance les tests et passe à l'étape suivante.

**But :** les monitors appartiennent à une organisation. Les droits viennent d'un rôle fixe
dans l'organisation. Chaque changement d'accès ou de configuration laisse une trace en
ajout seul.

**Architecture :**
- **Données :** deux tables, `organizations` et `memberships`. `monitors.organization_id`
  remplace `user_id`.
- **Droits :** un seul point de contrôle, `Membership.Role.can(_:)`. Le membre courant,
  `Member`, est chargé à chaque requête et à chaque événement live.
- **Journal :** `audit_events` est protégé par un trigger PostgreSQL qui refuse `UPDATE` et
  `DELETE`. On y écrit dans la même transaction que le changement.

**Stack :** swift-roost 3.6.0 (Spectro, ESW 1.15.0, pages live), PostgreSQL, Swift 6 en
mode strict.

**Spec :** `docs/superpowers/specs/2026-12-13-organisations-war-room-design.md`.

**Suite :** le plan de la partie 2, la war room, sera écrit quand celui-ci sera terminé, à
partir des interfaces réellement construites ici. Il reprendra aussi trois points de la
spec qui dépendent de la clôture d'un incident :
- la migration qui clôt les incidents existants déjà rétablis ;
- l'archivage refusé tant qu'un incident n'est pas **clos** ;
- la revérification des droits au join du channel.

## Contraintes globales

- **Rôles :** `admin`, `responder` et `observer`, un seul par adhésion. Un admin est
  toujours interne.
- **Droits**, tableau exact de la spec :
  - `manageMembers` : admin ;
  - `manageMonitors` : admin et responder ;
  - `receiveAlerts` : responder ;
  - `actOnIncident` : responder ;
  - `viewAudit` : admin et observer ;
  - tout membre actif voit les monitors, les incidents et la liste des membres.
- **Rien ne s'efface :**
  - pas de suppression de membre, de compte ou de monitor ;
  - `audit_events` est en ajout seul, garanti par un trigger.
- **Raison obligatoire** pour changer un rôle, désactiver un membre, réactiver un membre
  et archiver un monitor. Message : `Give a reason`.
- **Une organisation garde au moins un admin actif.** Message : `An organization keeps at
  least one active admin`.
- **Invitation :** liée à l'email invité, comparé en minuscules et sans espaces. Elle est
  valable 7 jours, à usage unique, et son jeton est stocké haché, comme les sessions.
- **Interface :** les textes de l'app sont en anglais, comme le reste de Vigie.
- **Pas de git dans Vigie,** donc pas de commit.
  - Le point de contrôle de chaque tâche est la suite complète des tests, lancée par
    Claude : `DB_HOST=127.0.0.1 DB_PORT=16139 ROOST_TEST_DB_NAME=vigie_scratch ROOST_ENV=test
    swift test --skip monitorsStreamStaysOpen`. Depuis swift-roost 4.0.0, les tests lisent
    `ROOST_TEST_DB_NAME`, et plus `DB_NAME`.
  - Ensuite, l'utilisateur lance `roost db migrate` sur sa base de dev.
- **Partage du travail :**
  - l'utilisateur tape le Swift, les migrations, les routes et les contrôleurs ;
  - Claude écrit les tests, les templates ESW, le CSS et FRICTIONS.md ;
  - un test d'une étape n'entre dans le dépôt qu'après le « c'est fait » de l'utilisateur.

## Points à surveiller

Ce sont les cas qu'un utilisateur rencontrera vite et que la spec ne détaille pas. Chacun a
son test dans la tâche indiquée.

1. **Un lien reçu par mail vers un monitor d'une autre organisation que la courante**
   s'ouvre quand même, puisqu'on est membre de celle du monitor. Tâche 2,
   `recordPagesFollowTheRecordsOrganization`.
2. **Une adhésion désactivée pendant qu'une page est ouverte :** la mise à jour suivante
   affiche « Access removed ». Tâche 2, `openPagesLoseAccessOnDeactivation`.
3. **Une invitation à `" Alice@Example.com "`** est acceptée par le compte
   `alice@example.com`, et refusée à tout autre compte. Tâche 4,
   `invitationIsBoundToItsEmail`.
4. **Un jeton expiré, déjà utilisé ou révoqué** est refusé avec un message clair, sans
   création d'adhésion. Tâche 4, `staleInvitationsAreRefused`.
5. **Le dernier admin qui se rétrograde ou se désactive** est refusé. Tâche 5,
   `lastAdminStays`.

---

### Tâche 1 : organisations, adhésions et monitors rattachés à une organisation

**Fichiers :**
- Créer :
  - `Sources/Vigie/Migrations/<ts>_create_organizations.swift`, avec `roost gen migration
    CreateOrganizations` ;
  - `Sources/Vigie/Models/Organization.swift` ;
  - `Sources/Vigie/Models/Membership.swift` ;
  - `Sources/Vigie/Contexts/OrganizationsContext.swift`.
- Modifier :
  - `Models/Monitor.swift` : `userId` devient `organizationId` ;
  - `Contexts/MonitorsContext.swift` : filtré par organisation ;
  - `Contexts/AccountsContext.swift` et `Controllers/RegistrationController.swift` :
    l'inscription crée l'organisation ;
  - `Contexts/UptimeContext.swift` et `Contexts/CertificatesContext.swift` : alertes aux
    responders, topic par organisation ;
  - `Models/MonitorAlert.swift` : `enqueue` prend des destinataires ;
  - `Live/*.swift` : topics par organisation ;
  - `App.swift` : la migration.
- Claude :
  - `Views/RegisterView` et son template : champ Organization ;
  - `Tests/VigieTests/TestSupport.swift` : fixtures ;
  - `Tests/VigieTests/OrganizationTests.swift` (nouveau) ;
  - mise à jour des tests existants.

**Interfaces :**
- Produit :
  - `@Schema("organizations") struct Organization { id: UUID, name: String, createdAt: Date }` ;
  - `@Schema("memberships") struct Membership`, avec les champs `id: UUID`,
    `organizationId`, `userId`, `role: Role`, `external: Bool`, `invitedBy: UUID?`,
    `createdAt`, `deactivatedAt: Date?` ;
  - dans `Membership` :
    - `enum Role: String, DatabaseValue, CaseIterable, Codable { case admin, responder, observer }`,
      stocké tel quel en texte : `@Column var role: Role = .observer` (la valeur par défaut
      est exigée par `@Schema`, FRICTIONS #51) ;
    - `var isActive: Bool` ;
  - `struct OrganizationsContext { let repo: any Repo }`, avec :
    - `static let sessionKey = "organization_id"` ;
    - `create(name: String, admin: User) async throws -> (Organization, Membership)` ;
    - `activeMembership(of userId: UUID, in organizationId: UUID) async throws -> Membership?` ;
    - `responderEmails(of organizationId: UUID) async throws -> [String]`, les responders
      actifs seulement ;
  - le plug `fetchCurrentOrganization()`, après `fetchCurrentUser()`, qui garde en session
    une organisation dont l'utilisateur est membre actif. `topics` est synchrone et ne voit
    pas la base (FRICTIONS #52), il lit donc `Connection.currentOrganizationID: UUID?` ;
  - `MonitorEvent.topic(_ organizationId: UUID) -> String`, qui donne
    `"monitors:<organizationId>"` ;
  - `MonitorsContext(repo:organizationId:)`, filtré par `\Monitor.organizationId` ;
  - `MonitorAlert.enqueue(for:recipients: [String], webhooks:in:subject:body:webhookText:)`.
- Consomme : `AccountsContext.register`, `UptimeContext.record`,
  `CertificatesContext.record`, tels qu'ils existent aujourd'hui.

- [x] **Étape 1 : Claude écrit les tests qui échouent**, dans `OrganizationTests.swift`
  - `signupCreatesItsOrganization` : `register(email:password:organization: "Acme")`
    renvoie un utilisateur, et il existe une `Organization` nommée `"Acme"` avec une
    `Membership` de rôle `.admin`, active, avec `invitedBy == nil`.
  - `signupNeedsAnOrganizationName` : un nom vide lève `ValidationErrors`, avec
    `["organization"] == ["Enter your organization's name"]`.
  - `monitorsBelongToTheirOrganization` : un monitor de l'organisation A est absent de
    `MonitorsContext(repo:organizationId: B).list()`, et `get` y lève `notFound`.
  - `alertsGoToActiveResponders` : un responder actif reçoit le mail du passage à `down`.
    Un admin, un observer et un responder désactivé ne le reçoivent pas
    (`sentEmails.map(\.to)`).
  - Fixtures dans `TestSupport` :
    - `makeOrganization(_ name: String, admin: User, in:) -> Organization` ;
    - `addMember(_ user: User, to: Organization, role: Membership.Role, external: Bool = false, in:) -> Membership` ;
    - `organization(of user: User, in:) -> UUID` : la première organisation de
      l'utilisateur, créée au besoin avec lui comme responder, pour que les tests
      existants reçoivent toujours les alertes ;
    - `makeMonitor(_ name:, for owner: User, in repo:)` passe par cette organisation.
  - `sessionKeepsTheOrganization` : après l'inscription par le formulaire, `/monitors`
    liste les monitors de l'organisation et donne le lien `/status/<organisation>`.
- [x] **Étape 2 : vérifier qu'ils échouent à la compilation.** `Organization` et
  `Membership` n'existent pas encore.
- [x] **Étape 3 : migration `CreateOrganizations`.**
  - `organizations` : `id uuid` (par défaut `gen_random_uuid()`), `name text not null`,
    `created_at`.
  - `memberships` :
    - les clés étrangères `organization_id` et `user_id` ne sont pas en cascade, puisqu'on
      ne supprime jamais ;
    - `role text not null`, avec un check `role IN ('admin','responder','observer')` ;
    - `external boolean not null default false` ;
    - `invited_by uuid null`, référence `users` ;
    - `created_at`, `deactivated_at` ;
    - l'unique `(organization_id, user_id)` ;
    - un check `NOT (role = 'admin' AND external)`.
  - `monitors` : ajouter `organization_id`, référence `organizations`.
  - Une étape `SQL(up:down:)` pour la reprise :
    - créer une organisation par utilisateur, **avec le même id que l'utilisateur** et son
      email comme nom ;
    - créer une adhésion `admin` pour chacun ;
    - faire `UPDATE monitors SET organization_id = user_id` ;
    - puis `organization_id` passe en `NOT NULL`, et on retire `user_id`.
- [x] **Étape 4 : modèles `Organization` et `Membership`.** Dans `Monitor`,
  `@ForeignKey var organizationId: UUID` remplace `userId`.
- [x] **Étape 5 : `OrganizationsContext.create` et `responderEmails`.**
  `AccountsContext.register` prend `organization: String` et crée l'utilisateur,
  l'organisation et l'adhésion admin dans sa transaction.
- [x] **Étape 6 : brancher l'organisation partout.**
  - `MonitorsContext` est filtré par organisation.
  - `init(_ conn)` prend l'organisation en session. C'est provisoire : la tâche 2 la
    remplace par le membre courant.
  - Les topics passent par `MonitorEvent.topic(organizationId)`.
  - `UptimeContext` et `CertificatesContext` envoient à `responderEmails`, au lieu du
    propriétaire.
- [x] **Étape 7 : Claude lance la suite complète.** Résultat attendu : tous les tests
  passent, anciens et nouveaux.
- [x] **Étape 8 : l'utilisateur lance `roost db migrate`**, puis Claude vérifie la reprise
  sur la base de dev en lecture seule :
  - autant d'organisations que d'utilisateurs ;
  - aucun monitor sans organisation.

### Tâche 2 : les droits et le membre courant

**Fichiers :**
- Créer :
  - `Sources/Vigie/Models/Permission.swift` ;
  - `Sources/Vigie/Contexts/Member.swift`.
- Modifier :
  - `MonitorsContext` : prend un `Member`, et les écritures exigent `manageMonitors` ;
  - `Live/MonitorsLive.swift`, `Live/MonitorLive.swift` : revérification dans
    `handleEvent` et `handleInfo` ;
  - `App.swift` : la route `POST /organizations/:id/current`.
- Claude :
  - le sélecteur d'organisation dans le layout ;
  - la vue « Access removed » ;
  - `Tests/VigieTests/PermissionTests.swift`.

**Interfaces :**
- Produit :
  - `enum Permission: Sendable { case manageMembers, manageMonitors, receiveAlerts, actOnIncident, viewAudit }` ;
  - `extension Membership.Role { func can(_ permission: Permission) -> Bool }`, le tableau
    des contraintes globales ;
  - `struct Member: Sendable { let user: User; let membership: Membership }`, avec
    `role`, `organizationId` et `func can(_:) -> Bool` ;
  - `Member.current(_ conn: Connection) async throws -> Member` : l'organisation en
    session ; `NexusHTTPError(.forbidden)` sans adhésion active ;
  - `Member.of(_ conn: Connection, in organizationId: UUID) async throws -> Member?` et
    `Member.of(_ user: User, in organizationId: UUID, repo:) async throws -> Member?`,
    actif seulement ;
  - `MonitorsContext`, avec `organizationId` et `member: Member?` :
    - `init(repo:organizationId:)` lit seulement (la page de statut publique) ;
    - `init(member: Member, repo:)` ;
    - `init(_ conn: Connection, monitor id: UUID?) async throws` : l'organisation du
      monitor si le lecteur en est membre, sinon l'organisation courante (donc un 404) ;
      `init(_ conn)` lui passe `conn.params["id"]` ;
    - `create`, `update` et `delete` lèvent `NexusHTTPError(.forbidden)` sans
      `manageMonitors` ;
  - `MonitorEvent.topic(monitor: UUID)` et `MonitorEvent.broadcast(for: Monitor)`, qui
    prévient l'organisation et la page du monitor ;
  - `OrganizationsContext.organizations(of userId: UUID) -> [Organization]`, la plus
    ancienne adhésion d'abord, remplace `firstActiveMembership` ; le plug les range dans
    `Connection.memberOrganizations` pour le sélecteur.
- Consomme : `Membership`, `OrganizationsContext` (tâche 1).

- [x] **Étape 1 : Claude écrit les tests qui échouent**
  - `permissionTable` : les 15 cas (3 rôles × 5 permissions) du tableau exact.
  - `observersCannotChangeMonitors` : `create`, `update` et `delete` lèvent `forbidden`
    pour un observer. Le `list` d'un observer renvoie les monitors.
  - `switchingOrganization` : `POST /organizations/:id/current` vers une organisation dont
    on est membre change la liste `/monitors`. Vers une autre organisation : 404.
  - `recordPagesFollowTheRecordsOrganization` (point à surveiller n° 1) : un membre de A
    et de B, dont l'organisation courante est A, ouvre `/monitors/<id d'un monitor de B>`
    et obtient 200.
  - `openPagesLoseAccessOnDeactivation` (point n° 2) : on désactive l'adhésion, puis on
    appelle `MonitorLive.handleInfo`. Le rendu contient `Access removed` et plus le nom du
    monitor.
- [x] **Étape 2 : vérifier qu'ils échouent** (`Permission` est inconnu).
- [x] **Étape 3 : `Permission` et `Role.can(_:)`.**
- [x] **Étape 4 : `Member`.** `MonitorsContext(_ conn)` passe par `Member.current`. Les
  pages d'un enregistrement chargent `Member.of(user:organization:)` avec l'organisation
  de l'enregistrement.
- [x] **Étape 5 : la route qui change l'organisation courante**, un POST avec le jeton
  CSRF, qui redirige vers `/monitors`.
- [x] **Étape 6 : revérification dans les pages live.** `handleEvent` et `handleInfo`
  rechargent le `Member` ; sans adhésion active, l'état passe à `accessRemoved`.
- [x] **Étape 7 : Claude lance la suite complète.** Résultat attendu : tout passe.
- [x] **En plus, demandé pendant la tâche :** la suppression demande une confirmation dans une
  modale, sur la liste et sur la page du monitor (`deletingAsksFirst`).

### Intermède (fait) : créer, regarder et modifier un monitor dans une modale

Design : `docs/superpowers/specs/2026-12-13-modales-design.md`.
- La liste lit sa modale dans l'URL (`?new`, `?peek=<id>`, `?edit=<id>`) avec
  `handleParams`. Le hook `Modal` ouvre le `<dialog>`, et Échap renvoie `close-modal`.
- Après un enregistrement, la page patche vers `?peek=<id>`. Après une suppression depuis
  la fiche, elle patche vers `/monitors`.
- Tests : `ModalTests` (`listOpensModalsFromItsURL`, `observersOnlyLook`,
  `modalFormsSaveThenShowTheMonitor`). Frictions 54 et 55.

### Tâche 3 : le journal d'audit

**Fichiers :**
- Créer :
  - `Migrations/<ts>_create_audit_events.swift` : table, trigger et reprise ;
  - `Models/AuditEvent.swift` ;
  - `Contexts/AuditLog.swift` ;
  - `Live/AuditLive.swift`.
- Modifier :
  - `AccountsContext.register` : `organization.created` ;
  - `MonitorsContext.create` et `update` : `monitor.created`, `monitor.updated` ;
  - `App.swift` : `live("/audit", AuditLive())` dans le scope authentifié.
- Claude : le template de `/audit` et `Tests/VigieTests/AuditTests.swift`.

**Interfaces :**
- Produit :
  - `@Schema("audit_events") struct AuditEvent`, avec les champs `id: Int`,
    `organizationId`, `actorId: UUID?`, `actorEmail: String`, `action: String`,
    `subjectType: String`, `subjectId: String`, `details: String` (du JSON), `reason:
    String?`, `createdAt` ;
  - `enum AuditLog`, avec :
    - `record(_ action: String, by actor: User?, organization: UUID, subject: (type: String, id: String), details: [String: String] = [:], reason: String? = nil, in tx: any Repo) async throws` ;
    - un `actor` à `nil` signe « Vigie » ;
    - `events(of organization: UUID, limit: Int = 200, in repo: any Repo) -> [AuditEvent]`,
      les plus récents en premier ;
  - `details`, choix de Claude : un objet JSON de chaînes. `monitor.created` porte les
    champs du monitor, et `monitor.updated` porte seulement les champs changés, sous la
    forme `"avant → après"`. Une URL de webhook contient un secret : le journal dit
    seulement `set`, `none` ou `changed`. Un enregistrement sans changement n'écrit rien ;
  - `Monitor.auditFields` et `Monitor.auditChanges(to:)` ;
  - `Repo.atomically(_:)`, une transaction qui relance l'erreur d'origine (FRICTIONS 56) ;
  - `CurrentRoleKey` et `Connection.currentRole`, posés par `fetchCurrentOrganization`.
    La mise en page affiche le lien « Audit log » pour `viewAudit`.
- Consomme : `Member` et `Permission.viewAudit` (tâche 2).

- [x] **Étape 1 : Claude écrit les tests qui échouent**
  - `auditIsAppendOnly` : un `UPDATE`, un `DELETE`, puis un `TRUNCATE`, en SQL brut sur
    `audit_events`, lèvent tous `audit_events is append-only`.
  - `monitorChangesAreAudited` : créer, puis renommer un monitor écrit `monitor.created`,
    puis `monitor.updated`, avec `details` contenant l'ancien et le nouveau nom, et
    l'email de l'acteur.
  - `signupIsAudited` : `organization.created`, avec l'inscrit comme acteur.
  - `auditPageRights` : `/audit` répond 200 à un admin et à un observer, et 403 à un
    responder. Le lien du menu suit la même règle.
- [x] **Étape 2 : vérifier qu'ils échouent.**
- [x] **Étape 3 : migration.**
  - La table.
  - Une fonction et un trigger `BEFORE UPDATE OR DELETE` qui lèvent `audit_events is
    append-only`, posés avec `SQL(up:down:)`.
  - La reprise : un `organization.created` par adhésion admin dont `invited_by` est nul,
    avec cet admin comme acteur.
- [x] **Étape 4 : `AuditEvent` et `AuditLog.record`.** Appels dans `register`, `create` et
  `update`, chaque fois dans la même transaction que le changement.
- [x] **Étape 5 : `AuditLive`**, réservée à `viewAudit`, avec les plus récents en premier.
- [x] **Étape 6 : Claude lance la suite complète.**

### Tâche 4 : les invitations

> **Fait le 13 décembre 2026, codé par Claude à la demande de l'utilisateur.** Écarts
> avec ce qui suit :
> - pas de `Controllers/InvitationController` pour l'admin : inviter, renvoyer et révoquer
>   se font sur `/organization`. Les modales `?invite` et `?revoke=` et le bouton
>   « Resend » s'y ajoutent, avec une liste « Invited » que seuls les admins voient ;
> - `InvitationController` sert la page du lien (`GET /invitations/:token`, publique) et
>   l'acceptation (`POST`, connecté). La page connaît quatre cas :
>   - le lien ne marche plus (404) ;
>   - personne n'est connecté : « Create your account » ou « Log in ». Le login revient
>     sur la page grâce à `auth_return_to` ;
>   - le bon compte est connecté : « Join » ;
>   - un autre compte est connecté : il doit se déconnecter ;
> - `invite` renvoie `(invitation, token)`. Inviter à nouveau le même email révoque
>   l'invitation ouverte et en crée une nouvelle (`resent: yes` dans l'audit) : c'est le
>   « Resend ». Un index unique partiel garde une seule invitation ouverte par email ;
> - un membre actif donne « Already a member », un membre désactivé « Reactivate this
>   member instead » ;
> - le mail part dans la transaction : s'il ne part pas, l'invitation est annulée ;
> - `AccountsContext.register(email:password:invitation:)` crée le compte et l'adhésion
>   dans la même transaction, par `InvitationsContext.join` ;
> - tests (`InvitationTests`) : ceux de l'étape 1, plus `invitingAgainResends`,
>   `invitingAMember`, `invitationsAreChecked`, `joiningWithAnAccount` et
>   `organizationPageInvites`.

**Fichiers :**
- Créer :
  - `Migrations/<ts>_create_invitations.swift` ;
  - `Models/Invitation.swift` ;
  - `Contexts/InvitationsContext.swift` ;
  - `Controllers/InvitationController.swift`.
- Modifier :
  - `RegistrationController` : une inscription par invitation ne crée pas d'organisation ;
  - `App.swift` : les routes `GET` et `POST /invitations/:token`.
- Claude : les templates de la page d'invitation et le texte du mail dans la vue ;
  `Tests/VigieTests/InvitationTests.swift`.

**Interfaces :**
- Produit :
  - `@Schema("invitations") struct Invitation`, avec les champs `id`, `organizationId`,
    `email`, `role`, `external`, `tokenHash`, `invitedBy`, `createdAt`, `expiresAt`,
    `acceptedAt?`, `revokedAt?` ;
  - `struct InvitationsContext { let repo: any Repo; let mailer: any MailDelivery }`,
    avec :
    - `invite(email: String, role: Membership.Role, external: Bool, by: Member) async throws -> Invitation` :
      exige `manageMembers`, envoie le mail et audite `member.invited` ;
    - `pending(token: String) async throws -> Invitation?` : renvoie nil si expirée,
      acceptée ou révoquée ;
    - `accept(token: String, as user: User) async throws -> Membership` : vérifie l'email,
      crée l'adhésion et audite `invitation.accepted` ;
    - `revoke(_ id: UUID, by: Member) async throws` : audite `invitation.revoked`.
- Consomme : `Member`, `AuditLog`.

- [ ] **Étape 1 : Claude écrit les tests qui échouent**
  - `invitingSendsAMail` : un mail part vers l'email invité, avec un lien
    `/invitations/<jeton>`. La base ne contient que le haché du jeton.
  - `invitationIsBoundToItsEmail` (point à surveiller n° 3) : une invitation à
    `" Alice@Example.com "` est acceptée par le compte `alice@example.com`. Le compte
    `bob@example.com` est refusé avec `This invitation is for another email`.
  - `staleInvitationsAreRefused` (point n° 4) : un jeton expiré (`expiresAt` dans le
    passé), un jeton déjà accepté et un jeton révoqué rendent `pending == nil`, et
    `accept` lève une erreur. Aucune adhésion n'est créée.
  - `invitingADeactivatedMember` : renvoie l'erreur `Reactivate this member instead`.
  - `onlyAdminsInvite` : un responder lève `forbidden`.
  - `externalAdminsAreRefused` : `invite(role: .admin, external: true)` lève une erreur de
    validation.
  - `registeringFromAnInvitation`, de bout en bout : l'inscription par
    `/auth/register?invitation=<jeton>` a l'email prérempli. Elle ne crée pas
    d'organisation, et l'utilisateur atterrit membre avec le rôle invité.
- [ ] **Étape 2 : vérifier qu'ils échouent.**
- [ ] **Étape 3 : migration et modèle `Invitation`.**
- [ ] **Étape 4 : `InvitationsContext`.** Le jeton passe par `Auth.generateToken()` puis
  `Auth.sha256Hex`, et `expiresAt` vaut maintenant + 7 jours.
- [ ] **Étape 5 : `InvitationController` et l'inscription par invitation.**
- [ ] **Étape 6 : Claude lance la suite complète.** Ensuite, un essai à la main : une
  invitation arrive dans Mailpit et s'accepte avec un deuxième compte.

### Tâche 5 : la page des membres

> **Fait le 13 décembre 2026, sans les invitations, codé par Claude à la demande de
> l'utilisateur.** Écarts avec ce qui suit :
> - la page est `/organization` (`OrganizationLive`), titrée du nom de l'organisation ;
> - `list()` renvoie `[Member]` ;
> - les modales suivent l'URL, comme sur la liste des monitors : `?rename`, `?new`,
>   `?role=`, `?deactivate=` et `?reactivate=` ;
> - deux ajouts :
>   - renommer l'organisation, audité en `organization.renamed` ;
>   - créer une organisation par `POST /organizations`, ce qui bascule la session vers elle.
>     `OrganizationsContext.create` audite désormais lui-même `organization.created` ;
> - les refus des règles (dernier admin, admin interne) sont des erreurs de modèle,
>   affichées au-dessus du formulaire. « Give a reason » reste sur le champ `reason` ;
> - chaque changement de membre diffuse `OrganizationEvent.changed`, puis
>   `MonitorEvent.checked` sur les topics des monitors de l'organisation : les pages
>   ouvertes revérifient l'adhésion tout de suite ;
> - le journal d'audit est live (`OrganizationEvent`) ;
> - tests : `MemberTests`, avec en plus `adminsAreInternal`, `organizationPage` et
>   `newOrganizationSwitches`, et `AuditTests.auditLogIsLive` ;
> - la tâche 4 ajoutera les invitations à cette page.

**Fichiers :**
- Créer : `Contexts/MembersContext.swift`, `Live/MembersLive.swift`.
- Modifier : `App.swift`, avec `live("/members", MembersLive())`.
- Claude :
  - le template de `/members` : liste, formulaires d'invitation, de rôle et de raison ;
  - la bannière « Nobody gets alerts » sur `/monitors` ;
  - `Tests/VigieTests/MemberTests.swift`.

**Interfaces :**
- Produit : `struct MembersContext { let member: Member; let repo: any Repo }`, avec :
  - `list() async throws -> [(user: User, membership: Membership)]`, ouvert à tout membre
    actif ;
  - `changeRole(_ membershipId: UUID, to: Membership.Role, external: Bool, reason: String) async throws` ;
  - `deactivate(_ membershipId: UUID, reason: String) async throws` ;
  - `reactivate(_ membershipId: UUID, as: Membership.Role, reason: String) async throws` ;
  - `hasActiveResponder() async throws -> Bool` ;
  - toutes les écritures exigent `manageMembers` et auditent `member.role_changed`,
    `member.deactivated` ou `member.reactivated`, avec la raison.
- Consomme : `Member`, `AuditLog`, `InvitationsContext.invite` et `revoke`.

- [ ] **Étape 1 : Claude écrit les tests qui échouent**
  - `lastAdminStays` (point à surveiller n° 5) : le dernier admin actif qui se rétrograde
    ou se désactive lève `An organization keeps at least one active admin`. Avec deux
    admins, la même action passe.
  - `reasonsAreRequired` : `changeRole`, `deactivate` et `reactivate` avec `reason: "  "`
    lèvent `Give a reason`.
  - `roleChangesAreAudited` : `details` contient `from` et `to`, et `reason` est rempli.
  - `reactivationRestoresAccess` : après `reactivate`, `Member.of(...)` renvoie de nouveau
    le membre, avec le rôle choisi.
  - `everyoneSeesTheMembers` : un observer obtient `list()`, mais `changeRole` lève
    `forbidden`.
  - `noResponderBanner` : `/monitors` affiche `Nobody gets alerts` à l'admin d'une
    organisation sans responder actif, et ne l'affiche plus une fois qu'il en a un.
- [ ] **Étape 2 : vérifier qu'ils échouent.**
- [ ] **Étape 3 : `MembersContext`**, avec les règles du dernier admin et de l'admin
  interne, et la raison, dans la même transaction que l'audit.
- [ ] **Étape 4 : `MembersLive`** : événements `invite`, `revoke`, `change_role`,
  `deactivate`, `reactivate`, avec revérification du membre comme à la tâche 2.
- [ ] **Étape 5 : Claude lance la suite complète.**

### Tâche 6 : archiver au lieu de supprimer

> **Fait le 13 décembre 2026, codé par Claude à la demande de l'utilisateur.** Écarts
> avec ce qui suit :
> - les trois confirmations par `<dialog command="show-modal">` sont remplacées par une
>   modale liée à l'URL, comme ailleurs : `/monitors?archive=<id>` sur la liste et depuis
>   la fiche, `/monitors/<id>?archive` sur la page du monitor. La modale porte la raison
>   et affiche les refus ;
> - le refus pour incident en cours dit « Its incident is ongoing: archive it once the
>   incident ends » : Vigie n'a pas encore de bouton pour clore un incident à la main ;
> - un monitor archivé garde sa page, avec « Archived <date> by <email>. <raison> » lu
>   dans l'audit, sans Edit ni Archive. La liste les range dans une section repliée
>   « Archived » ;
> - un monitor archivé ne change plus (« An archived monitor doesn't change »), son ping
>   répond 404, et un check ou une lecture de certificat en cours pendant l'archivage
>   n'enregistre rien ;
> - `MonitorsContext.delete` reste, parce que `ResourceContext` l'exige : elle lève 405
>   (FRICTIONS #60) ;
> - tests (`ArchiveTests`) : en plus de ceux de l'étape 1, `archivedMonitorsDontChange`
>   et `archivingFromThePages`. `DeleteConfirmationTests` est retiré, et les tests qui
>   supprimaient archivent désormais.

**Fichiers :**
- Créer : `Migrations/<ts>_archive_monitors.swift`.
- Modifier :
  - `Models/Monitor.swift` : `archivedAt: Date?` ;
  - `MonitorsContext` : `archive(_:reason:)`, et la suppression disparaît ;
  - `MonitorController` : plus d'action `delete` ;
  - `MonitorsLive` : l'événement `delete` devient `archive` ;
  - les jobs qui balaient les monitors (`CheckAllMonitorsJob`, `CertificatesContext.due`)
    ignorent les archivés.
- Claude : « Archive » à la place de « Delete monitor », dans la modale de confirmation
  déjà en place (`<dialog>` ouvert par `command="show-modal"`, sans JavaScript), qui reçoit
  le champ de la raison. Elle existe à trois endroits : la ligne de la liste, la page du
  monitor et sa fiche (`MonitorPeek`) ;
  `Tests/VigieTests/ArchiveTests.swift`.

**Interfaces :**
- Produit : `MonitorsContext.archive(_ id: UUID, reason: String) async throws`. Il exige
  `manageMonitors` et audite `monitor.archived`.
- Consomme : `Member`, `AuditLog`.

- [ ] **Étape 1 : Claude écrit les tests qui échouent**
  - `archivedMonitorsLeaveTheList` : le monitor archivé disparaît de `list()`, mais ses
    incidents restent en base.
  - `archivedMonitorsAreNotChecked` : `CheckAllMonitorsJob` ne pousse aucun check pour
    lui, et `due(at:)` ne le renvoie pas.
  - `archiveNeedsAReason`, et `archiveIsAudited`.
  - `ongoingIncidentBlocksArchive` : un monitor dont l'incident est en cours (`endedAt ==
    nil`) refuse l'archivage avec `Close its incident first`. La partie 2 durcira cette
    règle en « non clos ».
  - `monitorsCannotBeDeleted` : `DELETE FROM monitors` sur un monitor qui a des incidents
    lève une erreur de clé étrangère (`RESTRICT`).
- [ ] **Étape 2 : vérifier qu'ils échouent.**
- [ ] **Étape 3 : migration.** `archived_at`, et la contrainte
  `incidents.monitor_id` passe de `CASCADE` à `RESTRICT` (`dropConstraint`, puis
  `foreignKey`).
- [ ] **Étape 4 : `archive`, retrait de `delete`, filtres des jobs et de la liste.**
- [ ] **Étape 5 : Claude lance la suite complète,** et ajoute à FRICTIONS.md les frictions
  rencontrées dans cette partie.
