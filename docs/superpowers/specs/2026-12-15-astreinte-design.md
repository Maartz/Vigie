# Astreinte : le planning et les SMS

Design approuvé le 15 décembre 2026.

## Intention

Aujourd'hui, une panne envoie un mail à tous les responders. Au bout du délai d'escalade,
Vigie prévient les admins. Personne n'est désigné : tout le monde est réveillé, ou personne
ne se sent concerné.

Un outil d'astreinte doit réveiller **une seule personne, la bonne**. Les autres ne sont
dérangés que si elle ne répond pas. C'est ce que font PagerDuty et Opsgenie.

Le SMS est le canal qui réveille. L'utilisateur l'a demandé, en le simulant : Vigie n'a
pas de fournisseur et ne doit pas en dépendre.

## Buts

- **Le planning.** Une rotation par organisation dit qui est d'astreinte à chaque instant.
- **Les remplacements.** On peut couvrir quelqu'un sur une période donnée.
- **La page.** Quand un incident s'ouvre, la personne d'astreinte reçoit un SMS et un mail.
- **L'escalade.** Si personne ne prend l'incident dans le délai de l'organisation, tous les
  responders et les admins sont prévenus.
- **Prendre par SMS.** Répondre « 1 » prend l'incident.
- **Le numéro.** Il est confirmé par un code reçu par SMS.
- **La simulation.** En dev, les SMS sont visibles et on peut y répondre ; en test, ils
  se vérifient.

## Hors du coup

- Plusieurs couches de rotation, et les heures restreintes (« seulement la nuit »).
- Les appels téléphoniques, l'app mobile, les notifications push.
- Un vrai fournisseur de SMS. Il viendra plus tard, comme un adaptateur.
- Prévenir la personne qui prend la relève.
- Les règles de notification par personne (« SMS au bout de 5 min »).

## À éviter

- **Réveiller tout le monde par défaut.** Une organisation avec une rotation ne doit
  plus envoyer le premier mail à tous.
- **Perdre une alerte.** Si la personne d'astreinte ne peut pas être jointe (désactivée,
  plus responder, numéro retiré), Vigie revient au comportement actuel, et le flux de
  l'incident le dit.
- **Une porte d'entrée ouverte.** Une adresse publique qui accepte « From=+33… Body=1 »
  permettrait à n'importe qui de prendre un incident. Il n'y en a pas : la réponse simulée
  passe par une page de dev, montée seulement en dev et en test.

## Approches envisagées

**Qui reçoit l'alerte à l'ouverture d'un incident ?**

- **A, retenue par l'utilisateur.** La personne d'astreinte seule, par SMS et par mail.
  Au bout du délai d'escalade, tous les responders et les admins. C'est le modèle de
  PagerDuty : il règle le vrai problème.
- **B, écartée.** Le mail à tous comme aujourd'hui, plus un SMS à la personne d'astreinte.
  C'est plus simple, mais tout le monde est encore réveillé.

**Comment savoir qui est d'astreinte (choix de Claude) ?**

- **Calculé à la volée, retenue.** Une fonction pure lit la règle de rotation et les
  remplacements. Elle se teste seule, y compris aux changements d'heure. Une rotation
  modifiée s'applique tout de suite.
- **Créneaux générés à l'avance, écartée.** Une table remplie par un job. C'est plus
  lourd, et il faut tout régénérer à chaque modification.

## Ce qui est décidé

### Le numéro de téléphone

- **Sur `/account`**, section « Phone for on-call ».
- **Format international (E.164).** L'utilisateur tape un numéro. Vigie retire les espaces,
  points, tirets et parenthèses, et remplace `00` en tête par `+`. Le résultat doit suivre
  `^\+[1-9][0-9]{7,14}$`. Sinon : `Write the number with its country code, like +33 6 12 34 56 78`.
- **Confirmation.** Vigie envoie un code à 6 chiffres par SMS :
  `Vigie code: 123456. It confirms this number for on-call alerts. It expires in 10 minutes.`
  - Le code est haché (`Auth.sha256Hex`) et vit 10 minutes.
  - On a 5 essais. Un nouveau code remplace le précédent.
  - 5 codes par heure et par compte au plus.
- **Le numéro n'est enregistré qu'une fois confirmé** (`users.phone`,
  `users.phone_confirmed_at`). Retirer son numéro est permis. Si la personne est dans la
  rotation, voir « À éviter ».

### Les SMS simulés

- **`protocol TextSender: Sendable { func send(to phone: String, body: String) async throws }`.**
- **`OutboxTexts`** est l'implémentation par défaut (dev, test, et prod tant qu'il n'y a pas
  de fournisseur). Elle écrit chaque message dans la table `text_messages` (sortant ou
  entrant, numéro, texte, date).
- **`/dev/texts`**, monté seulement si `Roost.env` est dev ou test. La page liste les
  messages comme une conversation, par numéro, et offre un champ « Reply as +33… » qui
  simule la réponse.
- **Le texte des SMS est en ASCII**, pour rester en GSM-7 (160 caractères par segment) :
  pas de tiret long, pas de guillemets courbes, pas de « … ». Un nom de moniteur est coupé
  à 40 caractères.

### La rotation

- **Une seule par organisation** (`rotations`, `rotation_members`). Les admins la gèrent.
  Tout le monde la voit, observers compris.
- **Le rythme.** Chaque semaine (un jour et une heure) ou chaque jour (une heure).
- **Le fuseau horaire.** C'est celui de la rotation, choisi dans la liste des fuseaux.
  Par défaut : `Europe/Paris`.
- **Les membres.** Une liste ordonnée de membres actifs, responders ou admins, avec un
  numéro confirmé. Sinon : `Rex needs a confirmed phone number to be on call`.
- **La relève** se fait à l'heure locale du fuseau, changements d'heure compris : 09:00
  reste 09:00.
- **Modifier la rotation ne change pas qui est d'astreinte maintenant.** Si cette personne
  est encore dans la liste, la rotation continue à partir d'elle. Si elle n'y est plus, le
  premier de la liste prend le relais jusqu'à la prochaine relève. En pratique :
  `starts_at` = dernière relève moins `position` périodes.

### Les remplacements

- **`on_call_covers`** : qui couvre, du… au…, créé par qui.
- **Qui crée.** Un responder ou un admin du planning peut se mettre lui-même à la place de
  quelqu'un. Un admin peut mettre n'importe quel membre éligible. Même règle d'éligibilité
  que la rotation.
- **Les chevauchements.** Le remplacement le plus récent gagne.
- **La suppression.** Celui qui l'a créé, la personne qui couvre, ou un admin.
- **L'affichage.** « Sam for Rex », où Rex est la personne que la rotation prévoyait au
  début du remplacement.

### Qui est d'astreinte

- **`OnCallSchedule`** est pure : rythme, jour, heure, fuseau, `startsAt` et membres.
  Elle donne le créneau d'un instant (qui, début, fin) et les créneaux suivants.
- **`OnCallSchedule.resolve`** y applique les remplacements. `OnCallContext` est la seule
  façade du domaine : les pages, les jobs et l'escalade ne passent que par elle.
- **Sans rotation, ou sans membre**, il n'y a personne d'astreinte : tout se passe comme
  aujourd'hui.

### La page

- **À l'ouverture d'un incident**, et quand un moniteur retombe en panne, la personne
  d'astreinte reçoit :
  - un mail, celui d'aujourd'hui ;
  - un SMS : `Vigie: Payments webhooks is down (Connection refused). Reply 1 to take it. <lien>`.
- **Le retour à la normale** n'envoie pas de SMS. Le mail part à la personne d'astreinte et à
  celle qui a l'incident.
- **Les alertes de certificat** ne changent pas : un mail aux responders, sans SMS.
- **Les SMS passent par la file `monitor_alerts`**, comme les mails et les webhooks. Une
  colonne `channel` (`email`, `webhook`, `sms`) remplace la règle « pas de sujet = webhook ».
- **Une fois le SMS remis**, le flux de l'incident dit « Texted Rex Alvarez at +33… »
  (`alert_delivered`). La table `pages` garde qui a reçu quel incident sur quel numéro :
  c'est elle qui permet la réponse.
- **Si la personne d'astreinte ne peut pas être jointe**, le mail part à tous les
  responders comme aujourd'hui. Le flux note :
  `Rex Alvarez is on call but can't be paged: alerted every responder.`

### L'escalade avec une rotation

- **Le délai** et le job actuels ne changent pas. Seuls les destinataires changent.
- **Avec une rotation**, Vigie prévient tous les responders et les admins actifs : un mail,
  et un SMS pour ceux qui ont un numéro confirmé :
  `Vigie: nobody has taken the Payments webhooks incident in 15 min. Reply 1 to take it. <lien>`.
- **Sans rotation**, rien ne change : les admins, par mail.

### Répondre « 1 »

- **Le point d'entrée.** `OnCallContext.reply(from:body:)` reçoit un SMS entrant. La page de dev
  l'appelle, et un futur fournisseur appellera la même fonction.
- **« 1 »**, espaces ignorés, prend l'incident de la dernière page reçue sur ce numéro dans
  les dernières 24 heures. Il le prend au nom de la personne de cette page, si elle est
  toujours responder ou admin active, et seulement si personne ne l'a déjà
  (`take(onlyIfNobodyHasIt: true)`).
  - Pris : `Vigie: you have the Payments webhooks incident. <lien>`.
  - Déjà pris : `Vigie: Sam Whitfield has it already.`
  - Fermé ou rétabli : `Vigie: that incident is over.`
- **Autre chose** que « 1 » : `Vigie: reply 1 to take the incident.`
- **Un numéro inconnu**, ou sans page récente, ne reçoit rien.
- **Le flux** dit « Rex Alvarez took it by text ». C'est une nouvelle sorte d'entrée,
  `taken_by_text`, car le corps de `taken` nomme déjà la personne qui avait l'incident
  avant.
- **Un même numéro n'appartient qu'à un compte**, pour qu'une réponse désigne une seule
  personne : `This number belongs to another account`.
- **Le texte des SMS** passe les accents en ASCII (« Léa » devient « Lea ») et remplace
  les autres caractères par `?`.

### Les pages

- **L'onglet Escalation devient On-call** (`/organization/on-call`) :

  ```
  On call now   Rex Alvarez   until Mon 22 Dec, 09:00 CET          [Cover a shift]
  Next          Sam Whitfield, then Léa Fontaine

  Rotation      Weekly, Monday 09:00, Europe/Paris                 [Edit]
                1 Rex  2 Sam  3 Léa  4 Max
  Covers        Sam for Rex  Wed 17, 18:00 to Thu 18, 08:00        [Remove]
  Escalation    Not taken in 15 min: every responder and admin     [Change]
  ```

- **Le rail et la war room.** Un incident que personne n'a pris dit « Paged Rex Alvarez »
  au lieu de « Nobody yet », puis l'heure de l'escalade.
- **`/account`**, la section du numéro.
- **`/dev/texts`**, la boîte des SMS simulés.

### La graine de démo

- **Rex, Sam, Léa et Max** ont un numéro confirmé et sont dans une rotation hebdomadaire
  (lundi 09:00, Europe/Paris). Rex est d'astreinte.
- **Un remplacement** : Sam pour Rex une nuit.
- **L'incident Payments webhooks** a été envoyé à Rex par SMS ; la boîte de dev contient
  le SMS.

## Laissé à qui code

- Le nom des fonctions qui ne sont pas citées ici.
- L'interface pour ordonner les membres (boutons monter et descendre dans la modale).
- La mise en forme du numéro à l'affichage (E.164 tel quel convient).
