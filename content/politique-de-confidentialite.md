# Politique de confidentialité de Code Tank

**Version du 2026-12-01**

Code Tank est une plateforme de défis de code entre amis, à l'adresse `code-tank.ybdn.io`. Un «&nbsp;Boss&nbsp;» crée une campagne&nbsp;; des candidats y déposent du code&nbsp;; un jury d'IA (l'API Claude d'Anthropic) note les dépôts&nbsp;; le Boss vote puis publie les résultats. Cette page explique quelles données nous traitons, pourquoi, où, combien de temps, et ce que tu peux faire.

## 1. Qui est responsable du traitement

- **Responsable du traitement**&nbsp;: ybdn, qui édite Code Tank à titre non professionnel. Il l'est pour la plateforme et pour la transmission du code à l'API d'Anthropic.
- **Contact pour tes données et tes droits**&nbsp;: `support@ybdn.io` (objet préfixé «&nbsp;Code Tank —&nbsp;»). L'adresse `code-tank@ybdn.io` est seulement l'expéditeur des e-mails du service.
- **Signaler une faille**&nbsp;: `support@ybdn.io`.
- **Délégué à la protection des données**&nbsp;: non désigné&nbsp;: la loi ne l'impose pas à cette activité.

## 2. Les données que nous traitons

Elles viennent de toi, de GitHub (connexion) et, pour les audits, des résultats de l'API Claude. Base légale de tout ce qui suit&nbsp;: l'exécution du contrat que forment la charte et les conditions d'utilisation de Code Tank (article 6.1.b du RGPD), sauf mention contraire.

| Donnée | Finalité | Lieu | Durée |
|---|---|---|---|
| Identifiant GitHub et e-mail de connexion (aucun accès à tes dépôts) | Ouvrir ton compte, un seul par identité GitHub | Supabase (UE) | Durée de vie du compte (voir § 6) |
| Pseudo | Affichage public (campagnes, classement, résultats). Seules données de candidat publiques&nbsp;: le pseudo, et au classement les scores, le rang et les décisions du Boss avec leur justification. | Supabase (UE) | Tant que le compte existe&nbsp;; ensuite «&nbsp;candidat supprimé&nbsp;» ou «&nbsp;compte supprimé&nbsp;» |
| Déclarations de charte (date de version) et de majorité (18 ans ou plus) | Preuve de ce que tu as accepté, réserver le service aux majeurs | Supabase (UE) | Tant que le compte existe |
| État du compte, motifs de modération (entrée, suspension, rétablissement) | Te dire pourquoi, par e-mail, et garder la trace de la décision. Intérêt légitime (protéger les autres utilisateurs). | Supabase (UE), Brevo (e-mail) | Tant que le compte existe |
| Date de dernière connexion | Supprimer les comptes inactifs | Supabase (UE) | Tant que le compte existe |
| Archive zip de ton code, archive filtrée (sans binaires, images ni fichiers exclus) et liste des fichiers exclus | Contrôler le dépôt, le faire analyser par le jury d'IA, le mettre à disposition du Boss | Supabase (UE), temporairement Vercel (contrôles et jury), Anthropic (voir § 4) | Voir § 6&nbsp;: effacées 30 jours après la publication des résultats |
| Présentation (500 caractères), «&nbsp;demande&nbsp;» au jury (80 caractères, facultative), type de code, déclaration du droit de déposer | Présenter ton projet au jury et au Boss&nbsp;; contrôler la licence | Supabase (UE), Anthropic (présentation et demande) | Tant que le compte existe |
| Empreinte SHA-256 de l'archive, nombre de fichiers, tokens estimés | Preuve de ce qui a été jugé | Supabase (UE) | Tant que le compte existe |
| Alertes de manipulation et d'intégrité relevées dans le code (fichier minifié, script d'installation…) | Contrôles automatiques du dépôt. Intérêt légitime (intégrité du jury). | Supabase (UE) | Tant que le compte existe&nbsp;; les alertes ne sont lues que du Boss juge |
| Rapports, scores, notes par critère, entretiens du jury d'IA | Résultat de la campagne | Supabase (UE) | Tant que le compte existe&nbsp;; scores et notes restent sur la ligne anonymisée du classement |
| Note et commentaire du Boss sur ton dépôt, décisions du Boss (départage, disqualification) et leur justification | Compléter le jury et expliquer le classement | Supabase (UE) | Tant que le compte existe&nbsp;; la décision et sa justification publique restent sur la ligne anonymisée |
| Signalement d'une campagne (ton motif, le lien, la date, la décision) | Modérer les campagnes et te répondre par e-mail. Intérêt légitime (protéger les autres utilisateurs). | Supabase (UE), Brevo | Avec ton compte&nbsp;; un signalement traité est effacé un an après |
| Blocage d'une campagne (date et motif) | Faire cesser un contenu contraire à la charte. Intérêt légitime. | Supabase (UE) | Avec la campagne |
| E-mails du service (vérification, entrée, rappels, fin de délibération, résultats, inactivité, expiration d'une campagne) | T'informer. Aucun lien de pistage. | Brevo (France) | L'e-mail n'est pas conservé par nous&nbsp;; seule la date d'envoi l'est, avec la campagne ou le compte |
| Adresse IP du visiteur&nbsp;: jamais conservée en clair, seulement une empreinte calculée avec une clé secrète | Limiter la création de compte, l'inscription et le dépôt contre l'abus. Intérêt légitime. | Supabase (UE) | 24 heures |

Données propres au **Boss** (celui qui crée une campagne)&nbsp;:

| Donnée | Finalité | Lieu | Durée |
|---|---|---|---|
| Campagne (titre, thème, consigne, langages, dates, visibilité, nombre de places, lien d'invitation) | Organiser le défi | Supabase (UE) | Conservée avec ses résultats&nbsp;; le Boss supprimé devient «&nbsp;compte supprimé&nbsp;» |
| **Clé API Anthropic** du Boss | Appeler l'API Claude pour le jury. Test de la clé par un appel de comptage de tokens sur un texte fixe. | Supabase Vault (UE), chiffrée&nbsp;; jamais journalisée ni renvoyée au navigateur | Effacée dès la fin de la délibération, à l'expiration ou à la suppression de la campagne. Seuls ses 4 derniers caractères restent, avec la campagne. |
| Plafond de dépense, nombre de lancements, coûts des audits | Limiter et compter ce que la délibération coûte sur la clé du Boss | Supabase (UE) | Avec la campagne |
| Engagements acceptés au lancement (version du texte, date) | Preuve de ce que le Boss a déclaré | Supabase (UE) | Avec la campagne, puis effacés un an après sa fin |
| Journal des téléchargements d'archives filtrées (qui, quoi, quand) | Traçabilité de l'accès au code déposé. Intérêt légitime. | Supabase (UE) | Un an après la fin de la campagne |

L'adresse e-mail d'un compte n'est lue qu'au moment d'envoyer un message.

## 3. Ce que nous ne faisons pas

- Pas de mesure d'audience, pas de pistage, pas de publicité, pas de revente de tes données.
- Pas d'accès à tes dépôts GitHub&nbsp;: la connexion demande l'identité et l'e-mail, rien de plus.
- Pas d'exécution de ton code&nbsp;: il est lu et analysé par des contrôles automatiques, par le jury d'IA et par le Boss&nbsp;; il n'est jamais lancé.
- Pas d'entraînement de modèle par nous.

Nous te demandons de ne déposer aucun secret et aucun code confidentiel.

## 4. Qui reçoit tes données

| Destinataire | Rôle | Ce qu'il reçoit | Établissement et lieu de traitement |
|---|---|---|---|
| Le **Boss** de la campagne | Choisit l'analyse, juge et publie | Ton pseudo, ta présentation, ta demande, l'archive filtrée de ton code (téléchargeable par le Boss juge, qui s'engage à ne la garder ni la diffuser), tes rapports et tes résultats | Là où il se trouve |
| **Compte Anthropic du Boss** (API Claude) | Analyse du code par le jury d'IA | Ta présentation, ta demande et ton code filtré, envoyés avec la clé API du Boss | Anthropic Ireland, Limited si le Boss est dans l'EEE, en Suisse ou au Royaume-Uni&nbsp;; Anthropic, PBC ailleurs. Lieu de traitement non précisé. Sous-traitants d'Anthropic&nbsp;: [anthropic.com/subprocessors](https://www.anthropic.com/subprocessors) |
| Vercel | Hébergement du site et des fonctions privées (contrôles de dépôt, jury), tâche planifiée de conservation | Les données de navigation que le site transmet pour s'afficher&nbsp;; temporairement, ton archive pendant son contrôle et la délibération | Vercel Inc., société du Delaware, États-Unis. Installations principales aux États-Unis, ailleurs dans le monde possible. |
| Supabase | Base de données, stockage privé des archives, authentification, coffre (Vault) | Toutes les données du § 2 | Région UE. Entité contractante&nbsp;: Supabase Pte. Ltd., Singapour. |
| Brevo | Envoi des e-mails (SMTP), expéditeur `code-tank@ybdn.io` | Ton adresse e-mail et le contenu des messages | Brevo SAS (RCS Paris 498 019 298), France&nbsp;; selon le lieu, Brevo Inc. ou Brevo Germany (GmbH). Données hébergées chez OVH (France) et Google Cloud Platform (Belgique). |
| GitHub | Connexion (via Supabase Auth) | Ta demande de connexion&nbsp;; GitHub nous renvoie ton identité et ton e-mail. | GitHub B.V. (Amsterdam, Pays-Bas) et GitHub, Inc. (San Francisco, États-Unis) |

**Ce que fait Anthropic de ton code.** Ybdn est responsable de la transmission de ton code à l'API. Le Boss, client d'Anthropic, est responsable de traitement vis-à-vis d'Anthropic au sens du DPA d'Anthropic, et Anthropic est son sous-traitant. Relevé le 2026-11-20 dans les conditions de l'API (pas dans celles des abonnements grand public)&nbsp;:

- **Entraînement.** Sous les conditions commerciales d'Anthropic, ton code n'est pas utilisé pour entraîner ses modèles. Exception&nbsp;: si le Boss a rejoint le «&nbsp;Development Partner Program&nbsp;» d'Anthropic («&nbsp;Development Partner Mode&nbsp;» dans ses Service Specific Terms), les données envoyées sous son compte peuvent servir à l'entraînement. Le Boss s'engage au lancement à ne pas l'avoir rejoint&nbsp;; nous ne pouvons pas le vérifier.
- **Conservation.** Anthropic efface entrées et sorties de son côté sous 30 jours, sauf application de sa politique d'usage et obligation légale. Si sa modération signale un contenu, il peut le garder jusqu'à 2 ans (scores de classification, 7 ans).
- **Résultats de l'API Batches**&nbsp;: disponibles 29 jours après leur création.
- **Retours à Anthropic**&nbsp;: nous n'en envoyons aucun.

## 5. Transferts hors de l'Union européenne

- **Anthropic**&nbsp;: le Boss est contractant d'Anthropic Ireland, Limited (Boss dans l'EEE, en Suisse ou au Royaume-Uni) ou d'Anthropic, PBC (ailleurs). Un transfert hors UE est couvert par les clauses contractuelles types de l'UE incorporées au DPA d'Anthropic. Nous ne vérifions pas la résidence du Boss.
- **Supabase**&nbsp;: région UE. Pour ses propres transferts, clauses contractuelles types (décision d'exécution (UE) 2021/914, modules 2 et 3).
- **Vercel**&nbsp;: clauses contractuelles types de 2021 (décision 2021/914). Sa politique de confidentialité indique qu'il respecte le cadre de protection des données UE-États-Unis.
- **Brevo**&nbsp;: clauses contractuelles types et mesures complémentaires, cadre UE-États-Unis possible.
- **GitHub**&nbsp;: clauses contractuelles types de la Commission (décision 2021/914) et adhésion au cadre UE-États-Unis.

## 6. Durées de conservation

| Donnée | Durée |
|---|---|
| Compte (identifiant GitHub, e-mail, pseudo, déclarations) | Durée de vie du compte. Sans connexion depuis 24 mois&nbsp;: prévenu par e-mail, puis supprimé 30 jours après, sauf connexion de ta part. |
| Archive zip et archive filtrée | Effacées 30 jours après la publication des résultats. Campagne non publiée à sa date de résultats&nbsp;: effacées à son expiration. Dépôt retiré ou compte supprimé&nbsp;: effacées avec lui. Dépôt refusé par les contrôles&nbsp;: effacé au refus&nbsp;; si cet effacement échoue, ou si le dépôt n'est pas traité, sous 48 heures au plus. |
| Présentation, demande, empreinte, rapports, entretiens, votes, décisions | Tant que le compte existe. Après suppression du compte, ne restent que les scores, notes par critère, rang et décisions publiques, sur la ligne «&nbsp;candidat supprimé&nbsp;». |
| Clé API du Boss | Effacée à la fin de la délibération, à l'expiration ou à la suppression de la campagne. |
| Signalements | Avec le compte&nbsp;; un signalement traité est effacé un an après son traitement. |
| Journal des téléchargements, engagements du Boss | Un an après la fin de la campagne. |
| Adresse IP (empreinte seule) | 24 heures |
| Chez Anthropic | 30 jours&nbsp;; jusqu'à 2 ans si le contenu est signalé (voir § 4). |

Une tâche planifiée quotidienne applique ces durées. Tu peux supprimer ton compte à tout moment, par un bouton dans ton compte, avec confirmation, à effet immédiat. Si tu es Boss d'une campagne non publiée, elle expire&nbsp;: ta clé est effacée et les participants sont prévenus. Si les résultats ne sont pas publiés, ton dépôt est retiré avec ses audits. Tu peux aussi retirer ton dépôt et te désinscrire tant que la délibération n'a pas commencé.

## 7. Modération

Les signalements d'une campagne sont lus par ybdn, qui peut bloquer une campagne et suspendre ou rétablir un compte, en indiquant le motif par e-mail à la personne concernée. Un compte suspendu ne crée plus de campagne, ne s'inscrit plus et ne dépose plus.

## 8. Tes droits

Tu as le droit d'accéder à tes données, de les faire rectifier ou effacer (ou de supprimer toi-même ton compte, voir § 6), d'en demander la limitation, de t'opposer à un traitement fondé sur l'intérêt légitime et de les récupérer dans un format réutilisable (portabilité).

**Comment les exercer**&nbsp;: écris à `support@ybdn.io`. Nous répondons dans un délai d'un mois. Nous pouvons te demander de prouver ton identité. Pour ce qu'Anthropic détient sous le compte d'un Boss, c'est le Boss qui est ton interlocuteur auprès d'Anthropic&nbsp;; nous t'aidons à le joindre.

**Réclamation**&nbsp;: tu peux saisir la CNIL. Nous préférons que tu nous écrives d'abord, sans que ce soit obligatoire.

## 9. Cookies

Nous n'utilisons que les cookies strictement nécessaires à ta connexion. Aucun traceur, aucune mesure d'audience, aucune publicité.

## 10. Sécurité

- Connexion par GitHub avec les permissions minimales&nbsp;; droits vérifiés côté serveur et par la sécurité au niveau des lignes de la base.
- Archives en stockage privé, accès par liens signés de courte durée. Ton code n'est jamais exécuté.
- Clé API du Boss saisie dans un formulaire, envoyée au serveur puis chiffrée dans Supabase Vault&nbsp;; jamais stockée dans le navigateur ni écrite dans les journaux&nbsp;; clés du service côté serveur seulement.
- Limite de débit sur les routes sensibles, en-têtes de sécurité et politique de sécurité du contenu.

## 11. Mineurs

Code Tank est réservé aux majeurs. À la création du compte, tu déclares avoir 18 ans ou plus, et nous gardons la date de cette déclaration. Nous ne traitons pas sciemment de données de mineurs.

## 12. Modification de cette politique

Chaque texte porte une date de version&nbsp;; la version en vigueur est celle de cette page. Tout changement est annoncé par e-mail à tous les comptes 30 jours avant son entrée en vigueur, et ne s'applique jamais à une campagne en cours.
