# Code Tank, le site

Site public de Code Tank, plateforme de défis de code entre amis : chaque inscrit crée sa campagne et en devient le Boss.
Nuxt 4, TypeScript, rendu côté serveur, pnpm.

Le site est en cours de réécriture sur un schéma neuf : il contient pour l'instant l'accueil, la charte, la politique de
confidentialité, les mentions légales, les en-têtes de sécurité, la création de compte par GitHub (`/compte`) et le socle de
la base (`supabase/`, voir plus bas), les campagnes, l'inscription et le dépôt. Le contrôle des dépôts et la délibération
arrivent avec les stories suivantes.

## Commandes

```sh
pnpm install
pnpm dev          # http://localhost:3000
pnpm lint
pnpm typecheck
pnpm test         # construit le site et vérifie les pages et les en-têtes
pnpm build
```

## Utilitaires serveur

- `POST /api/compte` : crée le compte de la personne connectée par GitHub (pseudo, charte, majorité) par la RPC
  `creer_compte`, appelée avec la clé de service et l'id vérifié de la session ; limite par IP `compte` d'abord.
  Corps non JSON : **415**. Règle métier refusée : **409** `{ message }` en français.
  La version de la charte est `VERSION_CHARTE` (`shared/utils/compte.ts`), jamais reçue du client. Le compte naît
  `actif` en mode `ouvert`, `en_attente` en mode `liste_attente` ; en mode `ferme`, **409**.
- `POST /api/compte/pseudo` : change le pseudo d'un compte `en_attente` par la RPC `changer_pseudo`, appelée avec le JWT
  de la session (figé une fois le compte actif). Sans session : **401** ; corps non JSON : **415** ; refus : **409**.
- `server/middleware/admin.ts` : `/admin` et `/api/admin/**` répondent **404** à quiconque n'est pas admin (visiteur
  compris), d'après `est_admin()` appelée avec la session de l'utilisateur.
- `GET /api/admin/reglage` : mode d'accès courant (`{ mode }`). `POST /api/admin/reglage` : le règle par la RPC
  `regler_mode_acces`, avec le JWT de l'admin. Corps non JSON : **415** ; mode inconnu : **409**. Page : `/admin`
  (« Mode d'accès »), sans lien dans l'en-tête. Le rôle `admin` se pose à la main en SQL (voir `A-FAIRE.md`).
- `GET /api/admin/utilisateurs?etat=&q=` : les comptes (pseudo, e-mail, état, création, dernière connexion), 200 au plus, la liste
  d'attente d'abord, par la RPC `lister_comptes`. `POST /api/admin/entrees` `{ comptes: uuid[], motif }` : fait entrer 1 à 50 comptes
  `en_attente` par la RPC `faire_entrer` (`actif`, pseudo figé, une ligne `moderation` `entree` par compte), puis envoie à chacun
  « Tu es dans Code Tank » avec le motif (marque `compte.entree_prevenue_le` posée par la fonction avant l'envoi : un e-mail perdu
  plutôt qu'un doublon, jamais rejoué) ; rend `{ entres, prevenus }`. Configuration d'e-mail manquante : **500** avant toute entrée.
  Corps non JSON : **415** ; comptes mal formés : **400** ; règle refusée : **409**. Page : `/admin/utilisateurs` (filtre par état,
  recherche, sélection par lot, motif), liée depuis « Mode d'accès » (`/admin`).
- `POST /api/admin/comptes` `{ compte: uuid, motif, action: 'suspendre' | 'retablir' }` : suspend un compte `actif` (RPC
  `suspendre_compte`) ou rétablit un compte `suspendu` (`retablir_compte`), une ligne `moderation` par acte, puis envoie au compte
  l'e-mail avec le motif (suspension : recours `support@ybdn.io`) ; rend `{ prevenu }`. Un envoi direct, sans marque : un e-mail perdu
  plutôt qu'un doublon, jamais rejoué. Configuration d'e-mail manquante : **500** avant tout changement. Corps non JSON : **415** ;
  compte ou action mal formés : **400** ; règle refusée (propre compte, mauvais état, motif) : **409**. Un compte suspendu ne crée,
  ne s'inscrit ni ne dépose plus (`compte_actif()`), ses résultats publiés restent lisibles ; ses campagnes non publiées expirent
  (`expirer_campagne`) et le cron quotidien envoie les e-mails d'expiration (story 6.1) et efface les objets restés dans le bucket
  (`objets_abandonnes`) ; le rétablissement ne rouvre aucune campagne expirée. Boutons « Suspendre » et « Rétablir » sur
  `/admin/utilisateurs`.
- `GET /api/admin/campagnes?q=` : les campagnes (titre, adresse, statut, pseudo du Boss, blocage et motif), 200 au plus, les bloquées
  d'abord (RPC `lister_campagnes`) ; ni code, ni audit, ni rapport (AD-3). `POST /api/admin/campagnes` `{ campagne: uuid, titre, motif,
  action: 'bloquer' | 'debloquer' }` : bloque (RPC `bloquer_campagne`) ou débloque (`debloquer_campagne`), une ligne `moderation` par acte,
  puis envoie au Boss l'e-mail avec le motif (blocage : recours `support@ybdn.io`) ; rend `{ prevenu }` (même envoi direct, sans marque,
  que pour les comptes ; pas d'e-mail si le Boss a été supprimé). Mêmes codes que `/api/admin/comptes`. Page : `/admin/campagnes`
  (recherche, bouton et motif par ligne). Une campagne bloquée disparaît de l'accueil et de sa page publique, toute RPC du Boss et du
  candidat la refuse (`campagne_vivante`), l'échéance court (le cron l'expire) ; le Boss, dans son espace, et ses inscrits, sur
  `/campagnes/<adresse>` (RPC `lire_blocage`), lisent le motif au lieu du 404, les autres gardent le 404. Le déblocage ne change rien
  d'autre : le Boss relance ou termine la délibération. Une campagne expirée ne se bloque pas ; publiée et archivée, si.
- `POST /api/campagnes/<adresse>/signalement` `{ motif }` (story 7.1) : signale une campagne (RPC `signaler`, sous le JWT de l'appelant) ;
  compte `actif` seulement, campagne visible de lui (publique, ou sur invitation et inscrit ; ni brouillon, ni expirée, ni bloquée :
  **404** au message fixe), motif de 1 à 500 caractères (**409**), 5 signalements par 24 h et par compte (`consommer_debit`, **429**) ;
  le lien (`/campagnes/<adresse>`) est posé par la base. La fiche de campagne propose « Signaler cette campagne » au compte connecté,
  l'adresse `support@ybdn.io` au visiteur. `GET /api/admin/signalements` : les signalements (campagne, lien, motif, état, décision, date),
  200 au plus, les ouverts d'abord (RPC `lister_signalements`) ; avec le thème et le brief de la campagne ; ni code, ni audit, ni rapport, ni auteur (AD-3). `POST /api/admin/signalements`
  `{ signalement: uuid, titre, decision }` : traite un signalement `ouvert` (RPC `traiter_signalement`, `traite`, une seule fois) puis
  envoie à l'auteur l'e-mail « suite d'un signalement » avec la décision ; rend `{ prevenu }` (même envoi direct, sans marque, que pour la
  modération). Mêmes codes que `/api/admin/campagnes`. Page : `/admin/signalements`, liée depuis les autres pages `/admin`.
- `GET /api/boss` : état du compte connecté (`etat`) et ses campagnes, lus sous son JWT (RLS). `POST /api/boss` : crée une campagne en
  brouillon par la RPC `creer_campagne` (compte actif, une seule campagne active ; un brouillon échu passe d'abord en
  `expiree`), renvoie `{ slug }`.
  `GET`, `PATCH`, `DELETE /api/boss/[slug]` : la campagne (avec `compte_actif`, qui dit à la page si elle propose les actions, et `inscrits`, lu dans `campagne_phase`), son réglage (`modifier_campagne`, brouillon ou ouverte, règles
  non figées) et la suppression du brouillon (`supprimer_brouillon`), toutes avec le JWT de l'appelant. Tout autre compte
  que le Boss, visiteur compris : **404** ; corps non JSON (`POST`, `PATCH`, `DELETE`) : **415** ; règle métier : **409**.
  `POST /api/boss/[slug]/ouverture` : ouvre le brouillon par `ouvrir_campagne` (mêmes **404**, **415** et **409**).
  `GET /api/boss/[slug]` renvoie aussi `jeton_invitation` (campagne sur invitation, sinon nul), seule réponse qui le porte ;
  `POST /api/boss/[slug]/invitation` : nouveau lien par `regenerer_invitation`, renvoie `{ jeton_invitation }` (mêmes **404**
  et **415** ; campagne publique, bloquée ou échue, compte non actif : **409**). L'ancien lien n'ouvre plus rien.
  Correspondance des erreurs (`CT404` → 404, `P0001` → 409) : `server/utils/campagne.ts`. Pages : `/boss`, `/boss/[slug]`.
- `GET /api/campagnes` : campagnes publiques ouvertes de la vue `campagne_phase`, lues en anonyme (accueil). `GET
  /api/campagnes/[slug]` : une campagne de la vue, lue avec la session si elle existe (le Boss voit sa campagne sur
  invitation), sinon en anonyme, avec les critères et poids de `critere` ; hors de la vue (brouillon, invitation d'un
  autre, bloquée, expirée) ou slug hors forme : **404**. Avec une session, la page reçoit aussi `connecte`, `compte_actif`,
  `est_boss` et `inscrit` (lus sous RLS) ; les deux routes renvoient `places_restantes`. Pages : `/`, `/campagnes/[slug]`.
  Un inscrit voit aussi la campagne sur invitation par cette adresse, sans le lien.
- `GET /api/invitation/[jeton]` : la campagne du lien d'invitation par `lire_invitation`, même forme que
  `/api/campagnes/[slug]`, jamais le jeton. Jeton hors forme (64 caractères hexadécimaux), inconnu ou régénéré, campagne
  bloquée, brouillon ou expirée : **404** ; sans session : **401** (la page `/invitation/[jeton]` propose la connexion).
  Pas de limite de débit : 256 bits ne se devinent pas.
- `POST /api/campagnes/[slug]/inscription` (corps `{ connaissance: boolean, jeton?: string }`, la case de prise de
  connaissance de l'envoi à Anthropic et, pour une campagne sur invitation, le jeton du lien, **404** hors forme) et `DELETE /api/campagnes/[slug]/inscription` : inscription par `sinscrire` et désinscription par
  `se_desinscrire`, avec le JWT de l'appelant. Corps non JSON : **415** ; sans session : **401** ; slug hors forme ou
  campagne hors de `campagne_phase` : **404** ; règle métier (complet, hors phase, Boss juge, case non cochée…) : **409** ;
  limite de débit par compte (20 inscriptions par 24 h, tenue dans `sinscrire`, `CT429`) : **429**. La désinscription
  est refusée (**409**) tant qu'il y a un dépôt ou une réception en attente.
- Dépôt (story 3.3), avec le JWT de l'appelant, corps JSON (**415** sinon), session (**401**), slug dans `campagne_phase`
  (**404**) : `POST /api/campagnes/[slug]/depot/url` vérifie par `peut_deposer` qu'il peut déposer (mêmes gardes que
  `deposer`, sauf la limite de dépôts, contrôlée par `deposer` ; **409**), passe la limite de 20 envois par compte et par 24 h (**429**), construit le chemin
  `<campagne_id>/<participation_id>/<uuid>.zip` et le signe avec la clé de service (`{ chemin, jeton }`) : le zip part
  directement au bucket privé `depots`. `POST /api/campagnes/[slug]/depot` (corps `{ chemin, presentation, demande, droit }`) :
  `deposer` crée la réception `en_attente`, puis `appelerJury` sans attendre ; règle métier : **409**, limite de 10 dépôts
  par compte et par 24 h : **429**. `DELETE /api/campagnes/[slug]/depot` : `retirer_depot`, puis effacement du bucket des
  chemins rendus (clé de service ; un échec est journalisé) ; sans dépôt : **404**. `GET /api/campagnes/[slug]` renvoie
  aussi `reception` et `depot` de l'inscrit (lus sous RLS). Page : `/campagnes/[slug]/depot` (motifs d'un refus en phrases ;
  pour un dépôt accepté : fichiers retenus et exclus, tokens estimés, empreinte SHA-256 ; jamais les alertes).
- `GET /api/boss/[slug]/estimation` (story 4.2) : pour le Boss de la campagne (**404** sinon), `{ disponible: false,
  raison }` tant que la campagne n'est pas ouverte, vivante, non bloquée, à plus de 48 h de ses résultats (borne de
  `lancer_deliberation`, story 4.3), avec ses dépôts clos, sans réception en attente, sans clé déjà rangée, à moins de trois
  lancements et avec au moins un audit à envoyer (lue avec la clé de service, que le Boss ne lit pas sous RLS) ; elle reste
  disponible en `deliberation` sans clé (relance) ; sinon `{ disponible: true, pire_cas_usd, depense_usd }` par
  `estimer_pire_cas` et `depense_audits` (somme des `cout_usd` des lancements précédents) avec le JWT du Boss. Affiché dans le bloc « Délibération » de `/boss/[slug]`.
- `POST /api/boss/[slug]/lancement` (story 4.3, AD-4) : corps `{ plafond_usd, cle, engagements: [true, true, true], version }`.
  Ordre : Boss (**404**), JSON (**415**), limite de 10 essais par adresse et par 24 h (**429** : le site n'est pas un testeur
  de clés), corps (**400** ; **409** si `version` n'est plus celle de `shared/utils/engagements.ts`), forme de la clé
  (`sk-ant-`, jamais `sk-ant-oat`, jeu de caractères et longueur bornés : **400**), `count_tokens` sur un texte fixe sans
  code (`server/utils/anthropic.ts` ; refus 401 ou 403 : **400**, autre statut ou panne : **502**, sans consommer de
  lancement), puis `lancer_deliberation` avec la clé de service et l'id vérifié du Boss (refus de la base : **409**, plafond
  insuffisant avec l'écart), puis `appelerJury(…, 'lancement')`. Réponse `{ cle_fin, lancements }`. La clé n'est ni journalisée
  ni renvoyée ni citée par une erreur ; le journal ne porte que le statut de `count_tokens`.
- `POST /api/boss/[slug]/fin` (story 4.6, AD-5) : Boss (**404**), JSON (**415**), puis `terminer_deliberation` avec la clé de service et
  l'id vérifié du Boss. Campagne en `deliberation` sans clé : elle passe en `prete`, les audits non terminés en `echec` (un
  dépôt dont un audit est en échec n'a pas de score, ni classé ni noté zéro ; l'affichage vient à la story 5.4). Refus de la base
  (clé encore rangée : le jury travaille, autre étape, compte non actif, campagne bloquée ; une campagne échue se termine) : **409**. Réponse
  `{ statut: 'prete' }`. Sur `/boss/[slug]`, le bloc « Terminer la délibération » s'affiche en `deliberation` sans clé, à côté du
  formulaire de relance (nouvelle clé, plafond relevable, `lancements < 3`).
- `POST /api/boss/[slug]/actualisation` (story 4.7, AD-7) : Boss (**404**), JSON (**415**), campagne en `deliberation` (**409**
  sinon), puis `consommer_debit` sur une empreinte de la campagne (une fois par minute, tous onglets et adresses confondus) :
  sous la limite, `appelerJury(…, 'bouton')`. Réponse `{ etat, progression }` : `etat` vaut `lance`, `deja_en_cours`,
  `non_configure`, `echec`, ou `attente` (limite atteinte : **200** sans appel, un double clic n'est pas une erreur) ;
  `progression` vient de `progression_deliberation` (JWT du Boss). Sur `/boss/[slug]`, l'écran « Le jury délibère » (en
  `deliberation` avec une clé rangée) l'appelle à l'ouverture et au bouton « Actualiser », puis relit la campagne (un passage à
  `prete` se voit tout de suite, et ce constat envoie l'e-mail de fin). Juste après un lancement, l'appel d'ouverture consomme la
  minute de la limite : un Actualiser dans la minute répond `attente`, ce qui est voulu (le lancement vient d'appeler le jury).
- E-mail « délibération terminée » (story 4.7, AD-12) : `GET /api/boss/[slug]` d'une campagne `prete` pas encore prévenue, et le
  cron, appellent `prevenirFin` (`server/utils/fin.ts`) : `reserver_envoi(campagne)` (type `fin`) pose `fin_prevenue_le` et rend l'adresse du Boss
  au seul gagnant (rôle de service), qui envoie (`courrielFin`, `envoyerCourriel`). Un envoi en échec n'est pas rejoué
  (un e-mail perdu plutôt qu'un doublon) ; l'adresse n'est ni renvoyée ni journalisée.
- Dépôts du Boss (story 5.1, AD-9) : en `deliberation` ou `prete`, `GET /api/boss/[slug]` renvoie aussi `depots`
  (`depots_du_boss`, JWT du Boss ; alertes et `archive_disponible` pour le Boss juge seul, nulles pour le joueur ; vide à toute
  autre étape ; alertes d'intégrité regroupées par type, nombre et cinq exemples au plus). `GET /api/boss/[slug]/archives/[depot]` :
  requête d'un autre site ou d'un sous-domaine frère (`Sec-Fetch-Site` autre que `same-origin` ou `none`, **404**), forme uuid (**404** sinon), Boss (**404**), puis
  `journaliser_telechargement` (JWT du Boss), qui écrit la trace et rend le chemin de l'archive filtrée ; tout refus est le même
  **404**. Le site signe ensuite un lien de 60 s (clé de service, téléchargement) ; réponse `{ url }`. Signature en échec :
  **503**, la trace reste (un essai compte). Sur `/boss/[slug]`, le Boss juge voit chaque dépôt, ses alertes (en texte) et le
  bouton « Télécharger l'archive filtrée » à côté de « N'exécute jamais ce code. ».
- Votes du Boss juge (story 5.2, AD-9) : `depots` porte aussi, pour le Boss juge seul (nuls pour le joueur), `note_jury` (le jury a
  noté le dépôt : ni trop gros, un audit terminé par juré), `note_boss`, `commentaire_boss`, `votes_verrouilles` et `jury`, nul tant
  que les votes ne sont pas verrouillés (vote à l'aveugle), puis un élément par audit terminé : `{ jure, verdict, replique, notes:
  [{ cle, libelle, note }] }` (la note calculée d'outillage comprise), jamais les preuves, justifications, points forts ni pistes.
  `PUT /api/boss/[slug]/votes/[participation]` (corps `{ note, commentaire? }`) : forme uuid (**404**), Boss (**404**), JSON
  (**415**), note entière et commentaire texte ou absent (**400**), puis `voter` (JWT du Boss) : note de 0 à 10, commentaire de
  1 000 caractères au plus (espaces de bord retirés, vide : aucun), créé ou remplacé ; Boss joueur, étape autre que `deliberation`
  ou `prete`, campagne bloquée ou échue, compte non actif, votes verrouillés : **409** ; dépôt hors de la campagne : **404**.
  Réponse `{ note, commentaire }`. `POST /api/boss/[slug]/votes/verrouillage` : Boss (**404**), JSON (**415**), puis
  `verrouiller_votes` : campagne `prete`, un vote par dépôt noté par le jury, au moins un vote (**409** sinon) ; pose
  `verrouille_le` sur tous ses votes ; réponse `{ verrouille_le }`. Sur `/boss/[slug]`, un formulaire de vote par dépôt, le bloc
  « Verrouiller mes votes » en `prete`, puis le vote figé et, par agent, verdict, notes par critère et réplique.
- Répliques (story 5.3, SPECS § 6) : `depots` porte aussi `repliques`, en `prete` seulement, pour le Boss joueur et pour le Boss
  juge dont les votes sont verrouillés (nul sinon) : un élément par audit terminé `{ audit, jure, replique, masquee }`, sans note,
  verdict, preuve ni code. `POST /api/boss/[slug]/repliques/[audit]` (corps `{ masquee: booléen }`) : forme uuid (**404**), Boss
  (**404**), JSON (**415**), corps (**400**), puis `regler_replique` (JWT du Boss) : étape autre que `prete`, Boss juge aux votes
  non verrouillés, campagne bloquée ou échue, compte non actif : **409** ; audit hors de la campagne ou sans réplique : **404**.
  Seul `audit.replique_masquee` change (aucune note, aucune régénération) ; réponse `{ masquee }`. Sur `/boss/[slug]`, la section
  « Relire les répliques » : un bouton Masquer ou Démasquer par réplique.
- Classement et décisions (story 5.4, SPECS § 7, AD-8) : la vue `classement` ne stocke aucun score. Score des agents = Σ poids ×
  note / 10 sur `critere` (la note du critère calculé vient de `depot.note_outillage`) ; score final = score des agents (Boss
  joueur) ou 2/3 × agents + 1/3 × note du Boss × 10 (Boss juge, le tiers est une constante de la vue), arrondi à 0,1 (agents 80
  et 70, Boss 4 et 9 : 66,7 et 76,7). Un audit en `echec` : statut `echec` (« audit en échec »), ni score ni rang ; un inscrit
  sans dépôt n'y est pas. Rang partagé à égalité, le départagé passe devant ; `podium` à trois dépôts classés au moins ;
  un disqualifié est déduit (statut `disqualifie`, sans rang). Droits : `security_invoker = false` et filtre dans la vue, comme
  `campagne_phase` : seul le Boss de la campagne la lit, en `prete`, et le Boss juge après le verrouillage de ses votes (vote à
  l'aveugle de la story 5.2 intact) ; après publication (story 5.5), tous, visiteur compris, si la campagne est publique, le Boss et
  les inscrits seuls si elle est sur invitation. `manipulation` est réservée au Boss juge en `prete` (nulle ensuite, la vue étant
  publique) ; `notes` porte la note de chaque critère d'un dépôt classé (nulle pour le Boss joueur en `prete` : AD-9). `GET /api/boss/[slug]` porte `classement` (vide hors
  `prete` et `publiee`, ou avant verrouillage).
  `POST /api/boss/[slug]/decisions` (corps `{ participation, type: departage | disqualification, justification }`) : Boss (**404**),
  JSON (**415**), textes (**400**), forme uuid (**404**), puis `enregistrer_decision` (JWT du Boss) : Boss joueur, étape autre que
  `prete`, votes non verrouillés, campagne bloquée ou échue, compte non actif, justification vide ou de plus de 1 000 caractères,
  départage sans égalité de score avec un autre dépôt classé, disqualification sans manipulation relevée (`alerte_manipulation`
  ou `manipulation_detectee` d'un audit terminé), décision déjà prise : **409** ; dépôt hors de la campagne ou sans dépôt : **404**.
  Une décision de chaque type au plus par dépôt, qui ne se retire pas ; réponse `{ type, justification }`. Sur `/boss/[slug]`,
  la section « Classement » et ses formulaires de départage et de disqualification.
- Publication et résultats (story 5.5, SPECS § 7 et § 8, FR28, FR30, AD-9, AD-12) : `POST /api/boss/[slug]/publication` : JSON
  (**415**), Boss (**404**), puis `publier_campagne` (JWT du Boss, les deux Boss) : `prete` devient `publiee` et la base pose
  seule `campagne.publiee_le` ; Boss juge aux votes non verrouillés, étape autre que `prete`, campagne bloquée ou échue, compte non
  actif : **409**. Irréversible. Le site constate la publication et prévient chaque participant : `prevenirResultats`
  (`server/utils/resultats.ts`, appelée par la route sans attendre, et par le cron `GET /api/cron/conservation` en filet,
  compteur `resultats_prevenus`) ; `reserver_resultats` pose `participation.resultat_prevenu_le` de chaque participation inscrite,
  avec un dépôt et une adresse, avant l'envoi (un e-mail perdu plutôt qu'un doublon, comme la story 4.7) et rend l'adresse au seul
  rôle de service ; l'e-mail (`courrielResultats`) porte un seul lien, vers `/campagnes/[slug]/resultat`. Lectures :
  `GET /api/campagnes/[slug]/resultat` (session exigée : **401**) lit les vues `mon_entretien` (par juré : verdict, réplique non
  masquée, notes de ses critères ; puis score final et composantes, note et commentaire du Boss juge, `demande`) et `rapport` (notes
  par critère, justification, preuves `fichier:ligne`, points forts, pistes ; jamais la détection de manipulation) : le candidat
  pour son seul dépôt, campagne publiée non bloquée ; tout autre compte, Boss compris, n'a aucune ligne : **404**.
  `GET /api/campagnes/[slug]/classement` (visiteur compris) : pseudos, scores, notes par critère, rang, décisions et
  justifications, rien du vote du Boss ni de la manipulation. Pages `/campagnes/[slug]/resultat`, classement sur la page de
  campagne, bouton « Publier les résultats » sur `/boss/[slug]`.
- `server/utils/json.ts` : `exigerJson`, **415** pour toute route d'écriture dont le corps n'est pas du JSON.
- `server/utils/debit.ts` : limite de débit par adresse IP (`limiter`, plafonds dans `PLAFONDS`). L'IP n'est jamais stockée :
  seule son empreinte HMAC-SHA-256 (`NUXT_SECRET_DEBIT`) part à `consommer_debit`. Sans secret ou base injoignable : **503** ;
  au-delà du plafond : **429** avec `Retry-After`.
- `server/utils/anthropic.ts` : `formeCleValide` et `verifierCle` (count_tokens, délai de 10 s, aucun SDK, réponse jamais lue).
- `server/utils/jury.ts` : `appelerJury`, réveil du jury (dépôt privé) par `POST <NUXT_JURY_URL>`, jamais bloquant.
- `server/utils/conservation.ts` : `verifierCron`, contrôle de `CRON_SECRET` en temps constant (**404** sinon).
  `GET /api/cron/conservation`, appelée chaque jour par le planificateur de Vercel (`vercel.json`) : les tâches de
  conservation arrivent avec l'epic 6 (expiration, rappel et archivage ci-dessous ; la suppression des comptes inactifs ci-dessous ; les purges ci-dessous) ; elle réveille le jury (`appelerJury`, sans attendre ni échouer avec lui, filet d'AD-7), puis appelle
  `cloturer_cles_expirees` (story 4.6) : toute clé du Boss de plus de 48 h, ou dont la campagne n'est plus en `deliberation`, est
  clôturée de force (sans effet sous 48 h, revérifié sous le verrou), une campagne en erreur ne bloquant pas les suivantes ; enfin, il prévient le Boss de chaque campagne `prete` pas encore prévenue (`fins_a_prevenir`, `prevenirFin`). Réponse `{ cles_cloturees, echecs, fins_prevenues, resultats_prevenus, expirees, archivees, expirations_prevenues, rappels_prevenus, comptes_prevenus, comptes_supprimes, debit_purge, journaux_purges, receptions_refusees }` (story 5.5 : `resultats_a_prevenir`, `prevenirResultats` ; epic 6 : compteurs seuls, jamais une donnée personnelle). Le cron étant quotidien, une clé vit au plus 48 h + 24 h.
- Cycle de vie (epic 6) : le cron, une fois par jour, appelle `passer_echues('expirer')` (story 6.1 : toute campagne non publiée dont
  `date_resultats` est passée, bloquée comprise, passe `expiree`, sa clé du Boss est effacée de Vault, ses audits en vol
  abandonnés, rien n'est publié) et `passer_echues('archiver')` (story 6.3 : toute campagne `publiee` depuis plus de 30 jours passe
  `archivee`, ses résultats restent lisibles : classement, entretiens, rapports). Chaque passage traite **50 campagnes au plus**
  (le reste attend le suivant) et rend son compteur avec les chemins du bucket `depots` (zips, archives filtrées, zips de
  réception) que le cron efface (`effacerObjets`, AD-11) ; les lignes de dépôt restent. Puis il envoie, une seule fois chacun
  (`reserver_envoi` pose la marque avant l'envoi, `server/utils/cycle.ts`) : « campagne expirée » au Boss et aux participants
  inscrits (`expiration_prevenue_le`, 50 campagnes au plus par passage), et le rappel du Boss quand l'échéance tombe dans moins de
  3 jours (`rappel_prevenu_le`, campagne `ouverte`, `deliberation` ou `prete` non bloquée) avec ce qui reste à faire : lancer la
  délibération, la suivre, voter et verrouiller (Boss juge, `prete`) ou publier. Un échec d'une tâche est journalisé par code et ne
  fait pas échouer les autres. `expirer_campagne(campagne)` (rôle de service) expire une campagne sans regarder l'échéance et rend
  ses chemins : la suppression du compte d'un Boss (story 6.4) l'appelle. Une campagne expirée n'est plus active : son Boss en
  crée une autre.
- Purges (story 6.6) : `purger_debit()` efface les lignes `debit` de plus de 24 h (10 000 au plus par passage) ; `purger_journaux()`
  efface `telechargement` et `engagement` d'une campagne terminée depuis plus d'un an (`publiee` et `archivee` : depuis `publiee_le` ;
  `expiree` : depuis `date_resultats`, aucune colonne ne date l'expiration) et les `signalement` `traite` depuis plus d'un an (`traite_le`) ; 5 000 lignes de chaque au plus ; le cron les compte dans `journaux_purges`) ; `objets_abandonnes()`
  refuse (motif `CONTROLE_IMPOSSIBLE`) toute `reception` encore `en_attente` après 3 tentatives ou 24 h, puis rend (500 au plus) les
  objets du bucket `depots` de plus de 24 h que ni un `depot` (zip, archive filtrée) ni une réception en attente ne cite, que le cron
  efface par l'API Storage ; un objet resté est rendu au passage suivant. Rôle de service seul.
- Suppression de compte (story 6.4) : `DELETE /api/compte` (session vérifiée, JSON, corps `{ "confirmation": true }` sinon **400**) appelle
  `effacerCompte` (`server/utils/conservation.ts`) : `supprimer_compte(compte)` (rôle de service, `for update` sur chaque campagne
  concernée dans l'ordre des id), effacement des chemins rendus, puis `auth.admin.deleteUser` ; la ligne `compte` part avec l'utilisateur
  Auth (cascade). Rejouable : un compte déjà vidé rend `{}`. Une participation à une campagne non publiée, ou sans dépôt, disparaît avec
  son dépôt, ses audits, son vote et sa réception ; une participation avec dépôt à une campagne `publiee` ou `archivee` reste, `compte_id`
  nul, avec notes par critère, score, rang et décisions publiques (la vue `classement` la dit « candidat supprimé »), tout le reste vidé
  (colonnes de `depot` nullables, justifications, preuves et répliques des audits, commentaire du Boss) ; le Boss d'une campagne non
  publiée la fait expirer (`expirer_campagne`, participants prévenus par le cron), et toute campagne du Boss perd son `boss_id`
  (« compte supprimé »). `engagement` et `telechargement` gardent leur trace, `compte_id` nul. Un audit disparu est refusé par
  `enregistrer_audit` (CT404, ou CT409 si la campagne a expiré) : prive l'ignore. Page « Mon compte » : bouton, confirmation par case à cocher.
- Comptes inactifs (story 6.5) : le cron remet à nul `compte.prevenu_inactivite_le` des comptes reconnectés après la marque
  (`reinitialiser_inactivite`), prévient ceux dont `auth.users.last_sign_in_at` (à défaut `created_at`) date de plus de 24 mois, `en_attente`
  compris (`inactifs_a_prevenir`, `reserver_inactivite` pose la marque avant l'envoi, `prevenirInactivite`, `courrielInactivite`), puis
  supprime par `effacerCompte` ceux prévenus depuis plus de 30 jours sans connexion depuis (`inactifs_a_supprimer`). Lots de 50 au plus
  par étape et par passage ; un échec est journalisé par code et n'arrête pas les autres.
- `server/utils/courriel.ts` : `envoyerCourriel`, envoi d'un e-mail texte signé depuis `code-tank@ybdn.io` ; `courrielFin`, objet et texte de l'e-mail « délibération terminée » ; `courrielExpiration`, `courrielRappel` et `courrielInactivite` (epic 6).
- `server/utils/secret.ts` : `SECRET_MIN`, longueur minimale des secrets (32 caractères).
- `server/utils/session.ts`, `server/utils/publique.ts` : session vérifiée par Auth, lecture anonyme de PostgREST à délai court.

### Pile locale et tests d'intégration

```sh
pnpm stack:start   # base, Auth, PostgREST, stockage, passerelle
pnpm test:stack    # construit le site et le lance contre la pile (tests/stack/)
pnpm stack:stop
```

La pile est réduite pour tenir dans 3 Go (pas de studio, realtime, boîte mail, etc.). Ports décalés : API 54421, base 54422.
Les tests de pile créent leurs utilisateurs par l'API d'administration d'Auth, ajoutent l'identité `github` en SQL dans
`auth.identities` et ouvrent la session par mot de passe (une vraie connexion GitHub est impossible en CI). `pnpm db:types` régénère `app/types/database.types.ts`
depuis la base locale.

### Variables d'environnement (noms seulement, aucune valeur dans le dépôt)

Supabase : l'intégration Supabase de la Marketplace Vercel fournit déjà les trois premières variables (noms `SUPABASE_*`),
le site les lit telles quelles. Les noms `NUXT_PUBLIC_SUPABASE_URL`, `NUXT_PUBLIC_SUPABASE_KEY` et `NUXT_SUPABASE_SECRET_KEY`
sont l'alternative locale (tests, pile locale) et **l'emportent** sur `SUPABASE_*` si les deux existent.

| Variable | Rôle |
|---|---|
| `SUPABASE_URL` (ou `NUXT_PUBLIC_SUPABASE_URL`) | URL de Supabase. **Aussi nécessaire au build** : elle entre dans `connect-src` de la CSP. |
| `SUPABASE_PUBLISHABLE_KEY` (repli `SUPABASE_ANON_KEY` ; ou `NUXT_PUBLIC_SUPABASE_KEY`) | Clé publique (`sb_publishable_…` ou anon) |
| `SUPABASE_SECRET_KEY` (repli `SUPABASE_SERVICE_ROLE_KEY` ; ou `NUXT_SUPABASE_SECRET_KEY`) | Clé de service, serveur seulement |
| `CRON_SECRET` | Secret du planificateur (variable de Vercel, **sans préfixe `NUXT_`**), 32 caractères au moins ; sans lui, `/api/cron/conservation` répond 404 |
| `NUXT_SECRET_DEBIT` | Secret HMAC de l'empreinte des adresses IP (limite de débit), **32 caractères au moins** ; sans lui, les routes limitées répondent 503 |
| `NUXT_SITE_URL` | URL publique absolue du site (`https://…`), pour les liens des e-mails ; sans elle, aucun e-mail ne part |
| `NUXT_SMTP_HOST`, `NUXT_SMTP_PORT`, `NUXT_SMTP_USER`, `NUXT_SMTP_PASS` | SMTP (Brevo) |
| `NUXT_JURY_URL` | Facultatif : URL complète de `POST /api/jury` du projet Vercel du jury (dépôt privé). Sans elle ou sans le secret, le site n'appelle rien |
| `NUXT_JURY_SECRET` | Le secret de ce jury (`JURY_SECRET` de son projet), **32 caractères au moins** |
| `NUXT_ANTHROPIC_URL` | Ne se règle pas en ligne : URL du test `count_tokens` de la clé du Boss (défaut : `https://api.anthropic.com/v1/messages/count_tokens`), que les tests de pile pointent vers un faux serveur |

## Base de données

Postgres local via la CLI Supabase (dépendance de développement), Docker requis. `db:start` ne démarre que la base ;
la pile réduite avec Auth et API est `stack:start` (voir plus haut). Rien n'est lié à un projet distant.

```sh
pnpm db:start     # démarre Postgres (port 54422)
pnpm db:reset     # rejoue les migrations
pnpm db:test      # tests pgTAP de supabase/tests/
pnpm db:stop
```

Avec Colima, exporter `DOCKER_HOST=unix://$HOME/.colima/default/docker.sock` avant ces commandes.

Trois migrations datées du même jour (AD-13) :

- `…_tables.sql` : `revoke all` par défaut pour `anon` et `authenticated` sur les tables, séquences et fonctions créées
  ensuite par `postgres`, et retrait de l'`EXECUTE` implicite de `PUBLIC` ; tables `debit` (limite
  de débit), `verrou` (bail global du jury), `critere` (critères et poids du jury, seule source), `reglage` (ligne unique,
  `mode_acces`), `compte` (né de GitHub, pseudo unique sans tenir compte de la casse, figé une fois le compte actif) et
  `participation` (une ligne par compte et par campagne, `inscrit` ou `retire`, prise de connaissance datée ; `compte_id`
  nul si le compte est supprimé ; `boss_id` de `campagne` aussi) et `campagne` (statut = actes d'AD-2, bornes de dates et 10 places par contraintes, une campagne active par Boss par index
  unique partiel, `bloquee_le` et `motif_blocage` posés par la seule modération) ; bucket privé `depots` (20 Mo, zip
  seulement, aucune politique de stockage), `reception` (une par participation, `en_attente` ou `refusee` avec ses motifs,
  `tentatives`) et `depot` (un seul actif par participation, colonnes du contrôle et des tokens, AD-6).
- `…_fonctions.sql` : `consommer_debit` (compte, refuse ou enregistre en une transaction, verrou consultatif par empreinte et
  action), `prendre_verrou` (atomique : de deux prises simultanées, une seule réussit) et `rendre_verrou` ;
  gardes `est_admin()` et `compte_actif()` ; `creer_compte` (identité GitHub lue dans `auth.identities`, charte, majorité,
  pseudo ; compte `actif` en mode `ouvert`, `en_attente` en mode `liste_attente`, refus en mode `ferme`) ;
  `regler_mode_acces` (garde `est_admin()`, trois modes) ; `changer_pseudo` (compte de l'appelant, `en_attente` seulement) ;
  modération (epic 7) : `lister_comptes(etat, recherche)` et `faire_entrer(comptes[], motif)` (garde `est_admin()`, verrou des
  comptes dans l'ordre des id, écrit `moderation` et `entree_prevenue_le`) ; `suspendre_compte(compte, motif)` et
  `retablir_compte(compte, motif)` (garde `est_admin()`, verrou du compte, écrit `moderation`, rendent l'adresse ; la suspension
  expire les campagnes non publiées du Boss) ; la table `moderation` (`action` parmi `entree`,
  `suspension`, `retablissement`, `blocage`, `deblocage` ; `compte_id` ou `campagne_id` ; `motif` 1 à 500 ; `cree_le`) sert aussi
  à la story 7.4 ; `lister_campagnes(recherche)`, `bloquer_campagne(campagne, motif)` et `debloquer_campagne(campagne, motif)`
  (garde `est_admin()`, verrou de la campagne, écrivent `moderation`, rendent l'adresse du Boss ou null) et `lire_blocage(adresse)` (le
  motif, au Boss et aux inscrits seuls) ; signalements (story 7.1) : la table `signalement` (`etat` `ouvert` ou `traite`, `auteur_id` et `campagne_id` en cascade, `lien`, `motif` 1 à 500, `decision` 1 à 500, `cree_le`, `traite_le`), `signaler(campagne, motif)` (compte actif, campagne visible revérifiée, débit par compte), `lister_signalements()` et `traiter_signalement(signalement, decision)` (garde `est_admin()`, verrou, rend l'adresse de l'auteur) ;
  gardes `est_boss(campagne)` et `campagne_vivante(campagne)` (non bloquée, échéance non passée) ; déclencheur
  `garder_transition` (graphe d'AD-2, quel que soit l'écrivain) ; `creer_campagne` (slug tiré du titre),
  `modifier_campagne`, `supprimer_brouillon` et `ouvrir_campagne` (brouillon dont la clôture des dépôts est à venir), qui
  prennent d'abord la ligne `for update`, puis la garde `campagne_vivante` ; vue `campagne_phase` (`security_invoker =
  false`) : ce que le public voit d'une campagne, phase déduite de `now()` et des dates (`a_venir`, `inscriptions` où
  inscription et dépôt sont ouverts ensemble, `depots_clos` ; hors `ouverte`, le statut), ni brouillon, ni expirée, ni
  bloquée, et publique, ou dont l'appelant est le Boss, ou à laquelle il est inscrit, avec `places_restantes` calculées,
  sans `boss_id` ni jeton (elle lit la vue interne `campagne_calculee`) ; `sinscrire` (campagne publique, ou sur
  invitation avec son jeton exact, pour son Boss ou un inscrit, en phase d'inscription, verrou de la ligne campagne, Boss juge refusé, case cochée, places, limite de débit par compte
  `consommer_debit` sous l'empreinte SHA-256 de l'id, 20 par 24 h) et `se_desinscrire` (statut `ouverte`, ni dépôt ni réception en attente ; efface une réception refusée) ;
  `lire_invitation` (campagne d'un jeton, colonnes de `campagne_phase`) et `regenerer_invitation` (Boss, `for update`,
  `campagne_vivante`, compte actif, campagne sur invitation) ; `jeton_invitation` (256 bits de pgcrypto en hexadécimal)
  posé par `creer_campagne` et `modifier_campagne` pour une campagne sur invitation, retiré au passage en publique ;
  `modifier_campagne` refuse moins de places que d'inscrits, un Boss inscrit qui deviendrait juge et tout changement de
  visibilité dès le premier inscrit ; `peut_deposer` (gardes du dépôt, réception en attente refusée, rend la participation), `deposer` (`for update` sur
  la campagne, phase de dépôt, Boss juge refusé, case, présentation rognée 1 à 500, demande 80 au plus, chemin de sa
  participation et objet présent dans le bucket, limite de débit par compte 10 par 24 h,
  premier dépôt qui pose `regles_figees_le`), `retirer_depot` (`for update`, statut `ouverte` avant la clôture, rend les
  chemins de `effacer_archives`) et `effacer_archives(depot)` (zip et archive filtrée, seul chemin d'effacement, AD-11) ;
  pour prive (story 3.4), `noter_tentative_reception` (compte un essai, rend le nombre), `refuser_reception` (motifs
  `[{ code, message }]`, rend le zip à effacer) et `accepter_depot` (campagne ouverte et vivante, archive filtrée présente
  à côté du zip ; crée ou remplace le dépôt avec les mesures de prive et la déclaration de la réception, supprime la
  réception, rend les archives de l'ancien dépôt), toutes trois `for update` sur la campagne ; `estimer_pire_cas`
  (story 4.2 : pire cas en dollars des audits à envoyer, tarifs par `cout_tokens` ; Boss de la campagne ou
  rôle de service, **42501** sinon ; refusée au Boss avant la clôture des dépôts, pour ne pas trahir la taille des
  dépôts concurrents). Table `audit` (story 4.2) : un audit par couple dépôt × juré, créé par `lancer_deliberation` et écrit par les
  fonctions de la story 4.4. Délibération (story 4.3) : colonnes `plafond_usd`, `lancements` (3 au plus) et `cle_fin` (4
  derniers caractères de la clé) de `campagne`, table `engagement` (version et date de chaque lancement), table `telechargement` (story 5.1 : qui, quoi, quand pour chaque archive filtrée demandée ; la ligne survit au retrait du dépôt), table `vote_boss` (story 5.2 : une note de 0 à 10 et un commentaire facultatif du Boss juge par participation, `verrouille_le` ; part avec la participation) ;
  `depense_audits` (somme des `cout_usd`, Boss ou rôle de service) ; `lancer_deliberation(compte, campagne, clé, plafond, version)`
  (Boss de la campagne, aucune réception en attente, dépôts
  clos, 48 h au moins avant les résultats, moins de trois lancements, aucune clé rangée, dépensé + pire cas ≤ plafond ; crée
  ou remet en `a_envoyer` les audits, garde le coût et l'usage payés d'un audit en `echec`, passe en `deliberation`, et ne range la clé
  dans Vault, secret `cle_boss_<campagne>`, qu'en dernier), `lire_cle_boss` (nulle hors `deliberation`) et `effacer_cle_boss`.
  Clôture (story 4.6, AD-4 (4), AD-5 (3 à 5)), rôle de service seul : `cloturer_deliberation(campagne, forcer)` (verrou de la
  campagne ; refuse en `CT409` tant qu'un audit est `en_cours`, sauf `forcer`, le cron, qui l'abandonne ; passe en `echec` les
  audits `a_envoyer` ; efface la clé ; pose `prete` si tous les audits des dépôts non `trop_gros` sont `termine` et la campagne
  non bloquée, sinon la campagne reste en `deliberation` sans clé ; hors `deliberation`, elle n'efface que la clé ; rend l'état
  final), `terminer_deliberation(compte, campagne)` (Boss, compte actif, `deliberation` sans clé : `echec` pour les audits non
  terminés, puis `prete`) et `cloturer_cles_expirees()` (cron : clés de plus de 48 h ou hors `deliberation`, rend `{ cles_cloturees, echecs }`).
  Suivi (story 4.7) : `progression_deliberation(campagne)` (Boss seul : audits `termines`, `en_cours`, `echecs`, `a_envoyer` et
  `cout_usd`, la somme de `depense_audits`), `reserver_envoi(campagne, type)` (type `fin`, par défaut : pose `fin_prevenue_le` d'une campagne `prete` pas encore
  prévenue, non bloquée, dont le Boss a une adresse, et rend `{ slug, titre, email }`, null pour tout autre appelant ; type `rappel` : pose `rappel_prevenu_le`, rend `{ slug, titre, email, date_resultats, etape }` ; type `expiration` : pose `expiration_prevenue_le` d'une campagne `expiree`, rend `{ slug, titre, boss, candidats }`) et `fins_a_prevenir()` (ids des campagnes `prete` non bloquées dont le Boss a une adresse
  non prévenues).
  Jugement (story 5.1, AD-9), `authenticated` seul, gardes dans les fonctions : `depots_du_boss(campagne)` (Boss de la campagne en
  `deliberation` ou `prete`, sinon 0 ligne ; un dépôt actif par participation inscrite, alertes pour le Boss juge seul) et
  `journaliser_telechargement(campagne, dépôt)` (Boss juge, compte actif, `deliberation` ou `prete`, campagne vivante, dépôt de
  cette campagne d'une participation inscrite avec archive filtrée ; écrit `telechargement`, qui, quoi, quand, et rend le
  chemin ; tout refus en `CT404`, rien d'écrit). Votes (story 5.2), `authenticated` seul, verrou de la campagne : `voter(campagne,
  participation, note, commentaire)` (Boss juge, campagne vivante, compte actif, `deliberation` ou `prete`, dépôt actif d'une
  participation inscrite de la campagne, votes non verrouillés ; crée ou remplace la ligne) et `verrouiller_votes(campagne)` (mêmes
  gardes, `prete`, un vote par dépôt noté, au moins un vote ; pose `verrouille_le` partout). Internes, exécutables par aucun rôle :
  `depot_note(dépôt)` (ni trop gros, un audit terminé par juré) et `votes_verrouilles(campagne)`.
  Décisions (story 5.4), `authenticated` seul, verrou de la campagne : `enregistrer_decision(campagne, participation, type,
  justification)` (Boss juge, compte actif, `prete`, campagne vivante, votes verrouillés ; départage d'un dépôt à égalité de score,
  disqualification d'un dépôt à manipulation relevée) ; table `decision` (une par type et par participation).
  Publication (story 5.5), `authenticated` seul : `publier_campagne(campagne)` (Boss, campagne vivante, compte actif, `prete`,
  votes verrouillés du Boss juge ; pose `publiee_le`) ; `reserver_resultats(campagne)` et `resultats_a_prevenir()`, rôle de service
  seul (posent `participation.resultat_prevenu_le`, rendent adresses et campagnes à prévenir).
  Cycle de vie (stories 6.1 à 6.3), rôle de service seul, jamais `authenticated` : `expirer_campagne(campagne)` (verrou de la
  campagne ; `brouillon`, `ouverte`, `deliberation` ou `prete` passent `expiree`, la clé est effacée, les audits en vol abandonnés ;
  rend les chemins à effacer, null si la campagne n'est plus expirable), `archiver_campagne(campagne)` (`publiee` passe `archivee`, rend les
  chemins des dépôts), `passer_echues('expirer' | 'archiver')` (cron, 50 au plus, rend `{ n, echecs, chemins }`), `rappels_a_prevenir()` et
  `expirations_a_prevenir()` (ids, 50 au plus). Les vues `classement`, `mon_entretien` et `rapport` lisent aussi `archivee`. `campagne` porte `rappel_prevenu_le` et `expiration_prevenue_le`.
  Le déclencheur `campagne_cle_sortie` efface la clé et `cle_fin` à toute sortie de `deliberation` (`prete`, `expiree`), et
  `campagne_cle_suppression` à la suppression de la campagne (Vault n'a pas de clé étrangère).
  Audits écrits par prive (story 4.4, AD-5, AD-6), toutes `for update` sur la campagne et refusées hors `deliberation` :
  `cout_tokens(entrée, sortie, écriture de cache, lecture de cache, lot)`, seule source des tarifs (Opus 5.5 : 4 $ / 20 $
  / 8 $ / 0,40 $ le million, lots à moitié prix ; changer de modèle change cette fonction) ;
  `ecrire_tokens_exacts(dépôt, nb)` (écrit `nb_tokens_exact` ; au-delà de 100 000, `trop_gros` pour de bon et ses audits
  `a_envoyer` en `echec`, jamais recréés) ; `marquer_envoye(audits, batch_id)` (passe les `a_envoyer` en `en_cours` avec leur
  lot, ignore les autres, dont ceux d'un dépôt sans compte exact ou `trop_gros`, rend le nombre ; prive appelle donc
  `ecrire_tokens_exacts` sur chaque dépôt avant `marquer_envoye`) ; `enregistrer_audit(audit, statut, resultat, usage)` (`termine` ou `echec`, rend le
  reste du plafond). Contrat avec prive : `usage` est le tableau des tentatives payées, `[{ lot, input_tokens,
  output_tokens, cache_creation_input_tokens, cache_read_input_tokens }]` (entiers ≥ 0, absents ou `null` = 0), ou `null` ; son coût
  s'ajoute à `cout_usd` (écriture de cache au tarif d'une heure), ses tentatives à `usage` et `tentatives`. Pour `termine`,
  `resultat` est la sortie du juré (SPECS § 6) plus `modele` et `version_consignes` (rangés rognés dans leurs colonnes, 1 à 80 caractères hors blancs ; prive retire
  `\u0000` des textes du juré) : `criteres`
  couvre exactement les critères non calculés du juré dans `critere` (aucune note sur `outillage_doc`), notes entières de 0
  à 10 avec au moins une preuve `{ fichier, ligne, constat }`, `verdict` `convaincu` ou `pas_convaincu`, `replique` texte.
  Pour `echec`, `resultat` est ignoré. `termine` est refusé pour un dépôt `trop_gros`. Un refus n'écrit rien, pas même le coût payé : l'appel suivant pour le même audit
  porte toutes les tentatives payées depuis la dernière écriture réussie. Pas d'idempotence : chaque appel
  ajoute son usage ; ne pas rejouer un appel dont la réponse est perdue sans relire `audit.tentatives`. Une preuve porte une
  `ligne` entière ≥ 1.
- `…_droits.sql` : RLS sur toutes les tables ; fonctions du socle réservées au rôle de service ; `compte` lisible par son
  propriétaire seul, `creer_compte` exécutable par `service_role` seul ; gardes, `regler_mode_acces` et `changer_pseudo`
  par `authenticated` seul (leurs règles vivent dans les fonctions) ; `lister_comptes`, `faire_entrer`, `suspendre_compte`, `retablir_compte`, `lister_campagnes`, `bloquer_campagne`, `debloquer_campagne`, `lire_blocage`, `signaler`, `lister_signalements` et `traiter_signalement` de même ; `signalement` lisible par son auteur seul (RLS), sans écriture directe ; `moderation`
  sans politique ni droit client ni droit du rôle de service ; `reglage` lisible par l'admin seul (RLS sur
  `est_admin()`), sans droit du rôle de service ; `critere` en lecture seule pour tous,
  rôle de service compris,
  remplie des huit critères (100 points) ; `campagne` lisible par son Boss seul, le rôle de service n'en lit que six
  colonnes (prive, dont `brief` et `plafond_usd` pour la délibération) ;
  `creer_campagne`, `modifier_campagne`, `supprimer_brouillon` et `ouvrir_campagne` exécutables par `authenticated` seul
  (leurs règles vivent dans les fonctions) ; `est_boss`, `campagne_vivante` et le contrôle `verifier_reglages` par aucun
  client ; `campagne_phase` lisible par `anon` et `authenticated`, sans droit du rôle de service ; `campagne_calculee`
  lisible par aucun client ; `lire_invitation` et `regenerer_invitation` exécutables par `authenticated` seul (leurs règles
  vivent dans les fonctions) ; `participation`
  lisible par son compte seul (RLS), sans écriture directe, le rôle de service n'en lit que deux colonnes (prive) ;
  `sinscrire` et `se_desinscrire`
  exécutables par `authenticated` seul (leurs règles, limite de débit comprise, vivent dans les fonctions) ; `reception`
  et `depot` lisibles par le compte de leur participation seul (RLS, colonnes choisies : ni chemins, ni tentatives, ni
  faits, note d'outillage et alertes), sans écriture directe ; le rôle de service lit cinq colonnes de `reception`
  (prive) et six de `depot` (`id`, `participation_id`, `chemin_filtre`, `faits`, `nb_tokens_exact`, `trop_gros` : ce que
  prive envoie au jury) ; `peut_deposer`, `deposer` et `retirer_depot` exécutables par `authenticated` seul (leurs
  règles vivent dans les fonctions) ; `effacer_archives`, `noter_tentative_reception`, `refuser_reception` et
  `accepter_depot` par le rôle de service seul ; `audit` sans politique ni droit client, le rôle de service la lit
  seulement ; `estimer_pire_cas` et `depense_audits` exécutables par `authenticated` et le rôle de service (garde du Boss dans la fonction) ; `engagement`
  sans politique ni droit client ni droit direct du rôle de service ; `lancer_deliberation`, `lire_cle_boss` et
  `effacer_cle_boss` par le rôle de service seul (jamais `authenticated` : la règle `count_tokens` est tenue par la route) ;
  `cloturer_deliberation`, `terminer_deliberation` et `cloturer_cles_expirees` par le rôle de service seul (la route passe l'id
  vérifié du Boss), `reserver_envoi` et `fins_a_prevenir` par le rôle de service seul, `progression_deliberation` par `authenticated` seul
  (garde du Boss dans la fonction), leurs fonctions internes (`effacer_cle_sortie`, `audits_termines`, `abandonner_audits`) par aucun rôle ;
  `ecrire_tokens_exacts`, `marquer_envoye` et `enregistrer_audit` par le rôle de service seul, `cout_tokens` par aucun
  rôle ; `telechargement` sans politique, ni droit client ni droit du rôle de service (lue par personne depuis le site) ;
  `depots_du_boss` et `journaliser_telechargement` par `authenticated` seul (gardes dans les fonctions) ; `vote_boss` de même,
  écrite par `voter` et `verrouiller_votes`, `authenticated` seul ; `decision` sans politique ni droit direct (écrite par `enregistrer_decision`), vue `classement` en lecture pour `anon` et `authenticated` (filtre dans la vue : Boss en `prete`, public après publication), `enregistrer_decision` et `publier_campagne` par `authenticated` seul, vues `mon_entretien` et `rapport` en lecture pour `authenticated` (le candidat pour son seul dépôt), `reserver_resultats` et `resultats_a_prevenir` par le rôle de service seul ; le schéma `vault`
  est fermé à `anon` et `authenticated`.

Refus par défaut : `anon` et `authenticated` n'écrivent jamais directement dans une table ; les écritures passent par des
fonctions SQL. Les tests pgTAP (`supabase/tests/`) vérifient ces droits par rôle et l'atomicité de `prendre_verrou` (deux
sessions réelles par `dblink`).

Les textes légaux sont les fichiers de `content/`, rendus tels quels (Markdown). Ils ne contiennent que le texte publiable :
la source complète, avec notes de rédaction, reste hors de ce dépôt. Les polices sont auto-hébergées (Space Mono et Plus
Jakarta Sans, licence OFL) : le site n'appelle aucun service tiers.

## Déploiement

Vercel ne construit que `preprod` (préprod, `preprod.code-tank.ybdn.io`) et `prod` (`code-tank.ybdn.io`) ; `develop` se lance en local (`git.deploymentEnabled` dans `vercel.json`).

## Licence

[AGPL-3.0](LICENSE). Signaler une faille : voir [SECURITY.md](SECURITY.md).
