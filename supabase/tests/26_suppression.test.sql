-- Suppression de compte (story 6.4, FR5, AD-2, AD-11, § 9, § 13) : droits ; participation à une campagne non publiée ou sans dépôt
-- (supprimée avec dépôt, audits, réception, chemins rendus) ; participation avec dépôt à une campagne publiée ou archivée (ligne gardée,
-- « candidat supprimé », notes, score, rang et décisions intacts, le reste vidé) ; Boss d'une campagne non publiée (elle expire, clé
-- effacée, e-mail d'expiration aux participants seuls) ; suppression ensuite de l'utilisateur Auth ; audit disparu refusé sans effet.
-- Boss b1 à b5 : su ouverte, sv ouverte, sp publiée, sq publiée, sa archivée. Candidats x (supprimé) et y. b6 : sx en deliberation (clé),
-- et so publiée plus ancienne.
-- x : dépôt et audit en vol dans su, réception seule dans sv, dépôt dans sp (notes, vote, décision), rien dans sq, dépôt dans sa.
-- y : dépôt dans sp, sq et sx (audit en vol).
begin;
create extension if not exists pgtap with schema extensions;
select plan(41);

insert into auth.users (id, email)
select ('99400000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'a1', 'a2']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99400000-0000-4000-8000-0000000000' || h)::uuid, '994' || h, 'supp_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'a1', 'a2']) h;
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select s, ('99400000-0000-4000-8000-0000000000' || b)::uuid, 'Titre ' || s, 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10,
  now() - interval '10 days', now() - interval '5 days', now() + interval '5 days'
from (values ('supp-u', 'b1'), ('supp-v', 'b2'), ('supp-p', 'b3'), ('supp-q', 'b4'), ('supp-a', 'b5'), ('supp-o', 'b6')) x(s, b);
-- supp-o, plus ancienne campagne de b6, est publiée avant que supp-x existe (une seule campagne active par Boss).
update public.campagne set statut = 'ouverte';
update public.campagne set statut = 'deliberation' where slug in ('supp-p', 'supp-q', 'supp-a', 'supp-o');
update public.campagne set statut = 'prete' where slug in ('supp-p', 'supp-q', 'supp-a', 'supp-o');
update public.campagne set statut = 'publiee', publiee_le = now() where slug in ('supp-p', 'supp-q', 'supp-a', 'supp-o');
update public.campagne set statut = 'archivee' where slug = 'supp-a';
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
values ('supp-x', '99400000-0000-4000-8000-0000000000b6', 'Titre supp-x', 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10,
  now() - interval '10 days', now() - interval '5 days', now() + interval '5 days');
update public.campagne set statut = 'ouverte' where slug = 'supp-x';
update public.campagne set statut = 'deliberation' where slug = 'supp-x';
select set_config('t.' || substr(slug, 6), id::text, true) from public.campagne where slug like 'supp-%';
select vault.create_secret('valeur-factice-SUPPRESSION', 'cle_boss_' || current_setting('t.x'));
update public.campagne set cle_fin = 'SION' where slug = 'supp-x';
-- Participations : f1 x/u, f2 x/v, f3 x/p, f4 y/p, f5 x/q, f6 y/q, f7 x/a, f8 y/x.
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('99400000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.' || c)::uuid, ('99400000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values (1, 'u', 'a1'), (2, 'v', 'a1'), (3, 'p', 'a1'), (4, 'p', 'a2'), (5, 'q', 'a1'), (6, 'q', 'a2'), (7, 'a', 'a1'), (8, 'x', 'a2')) v(n, c, h);
-- Chemins : <campagne>/<participation>/<uuid>.zip ; d1 a une archive filtrée, f2 une réception.
insert into public.reception (participation_id, chemin_stockage, presentation, droit_declare_le) values
  ('99400000-0000-4000-8000-0000000000f2', current_setting('t.v') || '/99400000-0000-4000-8000-0000000000f2/99400000-0000-4000-8000-000000000002.zip', 'Présentation', now());
insert into public.depot (id, participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, nb_tokens_estime, note_outillage,
  alerte_manipulation, presentation, demande, droit_declare_le)
select ('99400000-0000-4000-8000-0000000000d' || n)::uuid, ('99400000-0000-4000-8000-0000000000f' || n)::uuid,
  current_setting('t.' || c) || '/99400000-0000-4000-8000-0000000000f' || n || '/99400000-0000-4000-8000-00000000000' || n || '.zip',
  case when n = 1 then current_setting('t.' || c) || '/99400000-0000-4000-8000-0000000000f1/99400000-0000-4000-8000-000000000001.filtre.zip' end,
  repeat('a', 64), 3, 100, 6, n = 3, 'Présentation de ' || n, 'Demande ' || n, now()
from (values (1, 'u'), (3, 'p'), (4, 'p'), (6, 'q'), (7, 'a'), (8, 'x')) v(n, c);
-- Audits en vol (d1 : sudo en cours, lint terminé ; d8 : sudo en cours) ; audits terminés de d3 et d4, avec justifications et preuves.
insert into public.audit (depot_id, jure, statut, resultat) values
  ('99400000-0000-4000-8000-0000000000d1', 'sudo', 'en_cours', null),
  ('99400000-0000-4000-8000-0000000000d1', 'lint', 'termine', '{"criteres": []}'),
  ('99400000-0000-4000-8000-0000000000d8', 'sudo', 'en_cours', null);
insert into public.audit (depot_id, jure, statut, resultat, usage, cout_usd)
select ('99400000-0000-4000-8000-0000000000d' || x.n)::uuid, j.jure, 'termine', jsonb_build_object(
  'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', x.note, 'justification', 'Justification ' || cle,
    'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "Constat"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
  'points_forts', '["Fort"]'::jsonb, 'a_ameliorer', '["Piste"]'::jsonb, 'verdict', 'convaincu', 'replique', 'Réplique de ' || j.jure),
  '[{"lot": true}]'::jsonb, 0.5
from (values (3, 8), (4, 7)) x(n, note), (select distinct jure from public.critere) j;
insert into public.vote_boss (participation_id, note, commentaire) values
  ('99400000-0000-4000-8000-0000000000f3', 4, 'Trop court'), ('99400000-0000-4000-8000-0000000000f4', 9, null);
insert into public.decision (campagne_id, participation_id, type, justification) values
  (current_setting('t.p')::uuid, '99400000-0000-4000-8000-0000000000f3', 'departage', 'Départagé sur la lisibilité.');
-- Traces du Boss b6 (sx) : engagement et téléchargement, qui survivent sans compte.
insert into public.engagement (campagne_id, compte_id, version) values (current_setting('t.x')::uuid, '99400000-0000-4000-8000-0000000000b6', 'v1');
select set_config('t.audit_d1', (select id::text from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d1' and jure = 'sudo'), true);
select set_config('t.audit_d8', (select id::text from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d8'), true);
create temp table avant as select participation_id, statut, score_agents, score, rang, podium, decisions, notes from public.classement where slug = 'supp-p';

-- Droits.
select is_empty($$select r from unnest(array['anon', 'authenticated']) r where has_function_privilege(r, 'public.supprimer_compte(uuid)', 'execute')$$,
  'anon et authenticated n''exécutent pas supprimer_compte');
select ok(has_function_privilege('service_role', 'public.supprimer_compte(uuid)', 'execute'), 'le rôle de service l''exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name = 'supprimer_compte'$$, 'PUBLIC ne l''exécute pas');
select is((select count(*) from avant), 2::bigint, 'avant : deux lignes classées dans supp-p');

-- Suppression de x.
set local role service_role;
select set_eq($$select unnest(public.supprimer_compte('99400000-0000-4000-8000-0000000000a1'))$$,
  format($f$values (%L), (%L), (%L), (%L), (%L)$f$,
    current_setting('t.u') || '/99400000-0000-4000-8000-0000000000f1/99400000-0000-4000-8000-000000000001.zip',
    current_setting('t.u') || '/99400000-0000-4000-8000-0000000000f1/99400000-0000-4000-8000-000000000001.filtre.zip',
    current_setting('t.v') || '/99400000-0000-4000-8000-0000000000f2/99400000-0000-4000-8000-000000000002.zip',
    current_setting('t.p') || '/99400000-0000-4000-8000-0000000000f3/99400000-0000-4000-8000-000000000003.zip',
    current_setting('t.a') || '/99400000-0000-4000-8000-0000000000f7/99400000-0000-4000-8000-000000000007.zip'),
  'les zips, l''archive filtrée et le zip de réception de x sont rendus, ceux de sq (sans dépôt) et de y non');
select is(public.supprimer_compte('99400000-0000-4000-8000-0000000000a1'), '{}'::text[], 'rejouée : rien à effacer');
reset role;

-- Campagne non publiée ou sans dépôt : tout disparaît.
select is((select count(*) from public.participation where id in
  ('99400000-0000-4000-8000-0000000000f1', '99400000-0000-4000-8000-0000000000f2', '99400000-0000-4000-8000-0000000000f5')), 0::bigint,
  'les participations de x à une campagne non publiée ou sans dépôt sont supprimées');
select is((select count(*) from public.depot where id = '99400000-0000-4000-8000-0000000000d1'), 0::bigint, 'son dépôt dans supp-u est supprimé');
select is((select count(*) from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d1'), 0::bigint, 'ses audits, en vol compris, aussi');
select is((select count(*) from public.reception where participation_id = '99400000-0000-4000-8000-0000000000f2'), 0::bigint, 'sa réception aussi');
select is((select count(*) from public.participation where compte_id = '99400000-0000-4000-8000-0000000000a1'), 0::bigint, 'plus aucune participation au nom de x');
-- Un audit disparu est ignoré par prive : refus typé, sans effet.
set local role service_role;
select throws_ok($$select public.enregistrer_audit(current_setting('t.audit_d1')::uuid, 'termine', '{}', null)$$, 'CT404', 'Audit introuvable.',
  'audit disparu : refus typé CT404, sans effet');
reset role;

-- Campagne publiée ou archivée avec dépôt : la ligne reste.
select is((select count(*) from public.participation where id in ('99400000-0000-4000-8000-0000000000f3', '99400000-0000-4000-8000-0000000000f7') and compte_id is null),
  2::bigint, 'les participations de x à supp-p (publiée) et supp-a (archivée) restent, compte_id nul');
select is((select to_jsonb(d) - 'id' - 'participation_id' - 'depose_le' from public.depot d where id = '99400000-0000-4000-8000-0000000000d3'),
  jsonb_build_object('chemin_stockage', null, 'chemin_filtre', null, 'sha256', null, 'nb_fichiers', 0, 'fichiers_exclus', '[]'::jsonb, 'nb_tokens_estime', 100,
    'nb_tokens_exact', null, 'trop_gros', false, 'faits', null, 'note_outillage', 6, 'alerte_manipulation', false, 'alertes_integrite', '[]'::jsonb,
    'presentation', null, 'demande', null, 'droit_declare_le', null),
  'son dépôt est vidé (chemins, empreinte, fichiers, faits, alertes, présentation, demande, déclaration), sauf la note d''outillage');
select is((select count(*) from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d3' and resultat::text ~ 'justification|preuves|replique|points_forts|verdict'),
  0::bigint, 'ses audits n''ont plus ni justification, ni preuve, ni réplique');
select is((select jsonb_agg(e order by e ->> 'cle') from public.audit a, jsonb_array_elements(a.resultat -> 'criteres') e
  where a.depot_id = '99400000-0000-4000-8000-0000000000d3' and a.jure = 'sudo'),
  '[{"cle": "erreurs_cas_limites", "note": 8}, {"cle": "securite", "note": 8}]'::jsonb, 'ses notes par critère restent');
select is((select cout_usd from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d3' and jure = 'sudo'), 0.5, 'le coût des audits reste');
select is((select note || ':' || coalesce(commentaire, 'nul') from public.vote_boss where participation_id = '99400000-0000-4000-8000-0000000000f3'), '4:nul',
  'la note du Boss reste, son commentaire est vidé');
select is((select justification from public.decision where participation_id = '99400000-0000-4000-8000-0000000000f3'), 'Départagé sur la lisibilité.',
  'la décision publique reste');
select is((select count(*) from public.depot where id = '99400000-0000-4000-8000-0000000000d7' and chemin_stockage is null), 1::bigint, 'le dépôt archivé est vidé aussi');
-- Le classement : « candidat supprimé », mêmes notes, score, rang et décisions ; y inchangé.
set local role anon;
select is((select pseudo from public.classement where participation_id = '99400000-0000-4000-8000-0000000000f3'), 'candidat supprimé', 'classement : candidat supprimé');
select is((select pseudo from public.classement where participation_id = '99400000-0000-4000-8000-0000000000f7'), 'candidat supprimé', 'classement archivé : candidat supprimé');
select is((select pseudo from public.classement where participation_id = '99400000-0000-4000-8000-0000000000f4'), 'supp_a2', 'le pseudo de y reste');
select is((select count(*) from public.classement where campagne_id = current_setting('t.q')::uuid and pseudo = 'candidat supprimé'), 0::bigint,
  'sans dépôt : aucune ligne pour x dans supp-q');
reset role;
select is_empty($$select statut, score_agents, score, rang, podium, decisions, notes, participation_id from avant
  except select statut, score_agents, score, rang, podium, decisions, notes, participation_id from public.classement where slug = 'supp-p'$$,
  'scores, rangs, notes, décisions : identiques avant et après');
select is((select count(*) from public.depot where id in ('99400000-0000-4000-8000-0000000000d4', '99400000-0000-4000-8000-0000000000d6', '99400000-0000-4000-8000-0000000000d8')
  and chemin_stockage is not null), 3::bigint, 'les dépôts de y sont intacts');

-- Sans supprimer_compte, un compte qui a encore une participation ne se supprime pas (pas de ligne « inscrit » sans compte).
select throws_ok($$delete from auth.users where id = '99400000-0000-4000-8000-0000000000a2'$$, '23503', null, 'compte avec participation : suppression Auth refusée');

-- L'utilisateur Auth part ensuite sans rien casser ni effacer ce qui reste.
select lives_ok($$delete from auth.users where id = '99400000-0000-4000-8000-0000000000a1'$$, 'l''utilisateur Auth de x se supprime');
select is((select count(*) from public.compte where id = '99400000-0000-4000-8000-0000000000a1'), 0::bigint, 'son compte part avec lui');
select is((select count(*) from public.participation where id in ('99400000-0000-4000-8000-0000000000f3', '99400000-0000-4000-8000-0000000000f7')), 2::bigint,
  'les lignes gardées restent');

-- Boss d'une campagne non publiée : elle expire.
set local role service_role;
select is(public.supprimer_compte('99400000-0000-4000-8000-0000000000b6'),
  array[current_setting('t.x') || '/99400000-0000-4000-8000-0000000000f8/99400000-0000-4000-8000-000000000008.zip'],
  'Boss : le zip de y dans sa campagne est rendu');
reset role;
select is((select statut from public.campagne where slug = 'supp-x'), 'expiree', 'sa campagne non publiée expire');
select is((select count(*) from vault.secrets where name = 'cle_boss_' || current_setting('t.x')), 0::bigint, 'sa clé est effacée de Vault');
select is((select statut from public.audit where depot_id = '99400000-0000-4000-8000-0000000000d8'), 'echec', 'l''audit en vol est abandonné');
select is((select count(*) from public.campagne where slug in ('supp-x', 'supp-o') and boss_id is null), 2::bigint,
  'ses campagnes n''ont plus de Boss (expirée et publiée)');
select is((select statut from public.campagne where slug = 'supp-o'), 'publiee', 'sa campagne publiée reste publiée');
set local role anon;
select is((select boss_pseudo from public.campagne_phase where slug = 'supp-o'), 'compte supprimé', 'la campagne publiée reste lisible, Boss « compte supprimé »');
reset role;
select lives_ok($$delete from auth.users where id = '99400000-0000-4000-8000-0000000000b6'$$, 'l''utilisateur Auth du Boss se supprime');
select is((select count(*) from public.engagement where campagne_id = current_setting('t.x')::uuid and compte_id is null), 1::bigint, 'sa trace d''engagement reste sans compte');
-- E-mail d'expiration : y seul, le Boss n'a plus d'adresse.
set local role service_role;
select is(public.reserver_envoi(current_setting('t.x')::uuid, 'expiration'),
  jsonb_build_object('slug', 'supp-x', 'titre', 'Titre supp-x', 'boss', null, 'candidats', jsonb_build_array('a2@example.org')),
  'les participants sont prévenus par le cron, sans adresse de Boss');
select throws_ok($$select public.enregistrer_audit(current_setting('t.audit_d8')::uuid, 'echec', null, null)$$, 'CT409', null, 'audit d''une campagne expirée : refus typé CT409');
reset role;

select * from finish();
rollback;
