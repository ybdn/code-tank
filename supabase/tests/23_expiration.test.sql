-- Expiration (story 6.1, FR31, AD-4 (4), AD-11, AD-12) : droits, passer_echues('expirer') depuis brouillon, ouverte, deliberation (clé présente)
-- et prete, rien de publié, campagne à venir et campagne publiée intactes, chemins rendus par expirer_campagne, RPC refusées au Boss
-- et au candidat, nouvelle campagne possible, e-mail réservé une fois (reserver_envoi 'expiration', expirations_a_prevenir).
-- Boss b1 à b4 : campagnes e1 brouillon, e2 ouverte, e3 deliberation (clé), e4 prete, toutes échues ; b5 : e5 à venir ; b6 : e6 publiée
-- échue ; b7 : e7 brouillon échu, que creer_campagne expire ; b8 : e8 à venir, expirée à la main (chemins). Candidats c2, c4, c9
-- (sans adresse) et a4 (retiré).
begin;
create extension if not exists pgtap with schema extensions;
select plan(36);

insert into auth.users (id, email)
select ('99300000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'c2', 'c4', 'c9', 'a4']) h;
update auth.users set email = null where id = '99300000-0000-4000-8000-0000000000c9';
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99300000-0000-4000-8000-0000000000' || h)::uuid, '993' || h, 'expi_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'c2', 'c4', 'c9', 'a4']) h;
-- Échues : ouverture, clôture et résultats dans le passé ; à venir : clôture dans 1 jour, résultats dans 5.
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select 'expi' || n, ('99300000-0000-4000-8000-0000000000b' || n)::uuid, 'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10,
  now() - interval '10 days', case when n in (5, 8) then now() + interval '1 day' else now() - interval '5 days' end,
  case when n in (5, 8) then now() + interval '5 days' else now() - interval '1 day' end
from generate_series(1, 8) n;
update public.campagne set statut = 'ouverte' where slug in ('expi2', 'expi3', 'expi4', 'expi5', 'expi6', 'expi8');
update public.campagne set statut = 'deliberation' where slug in ('expi3', 'expi4', 'expi6');
update public.campagne set statut = 'prete' where slug in ('expi4', 'expi6');
update public.campagne set statut = 'publiee', publiee_le = now() where slug = 'expi6';
select set_config('t.e' || substr(slug, 5), id::text, true) from public.campagne where slug like 'expi%';
-- e3 : la clé du Boss est rangée.
select vault.create_secret('valeur-factice-EXPIRATION', 'cle_boss_' || current_setting('t.e3'));
update public.campagne set cle_fin = 'TION' where slug = 'expi3';
-- Participations : c2 dans e2, e3 et e8 ; c4, c9 et a4 (retiré) dans e4. Dépôt de c2 dans e3 (archive filtrée comprise) et de c4 dans e4 ;
-- réception de c2 dans e2 ; dépôt et réception de c2 et c4 dans e8.
insert into public.participation (id, campagne_id, compte_id, etat, retire_le, connaissance_envoi_le)
select ('99300000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.e' || c)::uuid, ('99300000-0000-4000-8000-0000000000' || h)::uuid,
  e, case when e = 'retire' then now() end, now()
from (values (1, '2', 'c2', 'inscrit'), (2, '3', 'c2', 'inscrit'), (3, '4', 'c4', 'inscrit'), (4, '4', 'c9', 'inscrit'), (5, '4', 'a4', 'retire'),
  (6, '8', 'c2', 'inscrit'), (7, '8', 'c4', 'inscrit')) v(n, c, h, e);
insert into public.reception (participation_id, chemin_stockage, presentation, droit_declare_le) values
  ('99300000-0000-4000-8000-0000000000f1', current_setting('t.e2') || '/99300000-0000-4000-8000-0000000000f1/99300000-0000-4000-8000-000000000001.zip', 'Présentation', now()),
  ('99300000-0000-4000-8000-0000000000f7', current_setting('t.e8') || '/99300000-0000-4000-8000-0000000000f7/99300000-0000-4000-8000-000000000007.zip', 'Présentation', now());
insert into public.depot (id, participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
select ('99300000-0000-4000-8000-0000000000d' || n)::uuid, ('99300000-0000-4000-8000-0000000000f' || n)::uuid,
  current_setting('t.e' || c) || '/99300000-0000-4000-8000-0000000000f' || n || '/99300000-0000-4000-8000-00000000000' || n || '.zip',
  case when n in (2, 6) then current_setting('t.e' || c) || '/99300000-0000-4000-8000-0000000000f' || n || '/99300000-0000-4000-8000-00000000000' || n || '.filtre.zip' end,
  repeat('a', 64), 1, 100, 'Présentation', now()
from (values (2, '3'), (3, '4'), (6, '8')) v(n, c);
insert into public.audit (depot_id, jure, statut) values
  ('99300000-0000-4000-8000-0000000000d2', 'sudo', 'en_cours'), ('99300000-0000-4000-8000-0000000000d2', 'lint', 'termine');

-- Droits.
select is_empty($$
  select f, r from unnest(array['public.expirer_campagne(uuid)', 'public.passer_echues(text)', 'public.rappels_a_prevenir()',
    'public.expirations_a_prevenir()', 'public.reserver_envoi(uuid, text)']) f, unnest(array['anon', 'authenticated']) r
  where has_function_privilege(r, f, 'execute')
$$, 'anon et authenticated n''exécutent aucune fonction du cycle de vie');
select ok(has_function_privilege('service_role', 'public.expirer_campagne(uuid)', 'execute')
  and has_function_privilege('service_role', 'public.passer_echues(text)', 'execute')
  and has_function_privilege('service_role', 'public.expirations_a_prevenir()', 'execute'), 'le rôle de service les exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
  and routine_name in ('expirer_campagne', 'passer_echues', 'rappels_a_prevenir', 'expirations_a_prevenir', 'reserver_envoi')$$, 'PUBLIC n''en exécute aucune');

-- b7 crée une campagne : son brouillon échu expire, sans e-mail à envoyer (son Boss le sait, il n'a ni participant ni fichier).
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99300000-0000-4000-8000-0000000000b7","role":"authenticated"}', true);
select lives_ok($$select public.creer_campagne('Nouvelle', 'Thème', 'Brief', array['Go'], 'publique', 'juge', 5,
  now() + interval '1 day', now() + interval '5 days', now() + interval '10 days')$$, 'un brouillon échu ne bloque pas la création');
reset role;
select is((select statut || ':' || (expiration_prevenue_le is not null) from public.campagne where slug = 'expi7'), 'expiree:true',
  'brouillon échu expiré par creer_campagne : e-mail déjà réputé fait');

-- Cron : passer_echues('expirer'). e5 (à venir), e6 (publiée, échue) et e8 (à venir) ne bougent pas.
set local role service_role;
select is(public.passer_echues('expirer') - 'chemins', '{"n": 4, "echecs": 0}'::jsonb, 'quatre campagnes échues expirent : brouillon, ouverte, deliberation, prete');
select is(public.passer_echues('expirer'), '{"n": 0, "echecs": 0, "chemins": []}'::jsonb, 'second passage : rien');
reset role;
select is((select string_agg(slug || '=' || statut, ' ' order by slug) from public.campagne where slug in ('expi1', 'expi2', 'expi3', 'expi4', 'expi5', 'expi6', 'expi8')),
  'expi1=expiree expi2=expiree expi3=expiree expi4=expiree expi5=ouverte expi6=publiee expi8=ouverte', 'e1 à e4 expirées ; campagnes à venir et publiée intactes');
select is((select count(*) from vault.secrets where name = 'cle_boss_' || current_setting('t.e3')), 0::bigint, 'la clé du Boss de e3 est effacée de Vault');
select is((select cle_fin from public.campagne where slug = 'expi3'), null, 'cle_fin effacée');
select is((select statut from public.audit where depot_id = '99300000-0000-4000-8000-0000000000d2' and jure = 'sudo'), 'echec', 'l''audit en vol est abandonné');
select is((select statut from public.audit where depot_id = '99300000-0000-4000-8000-0000000000d2' and jure = 'lint'), 'termine', 'un audit terminé reste terminé');
select is((select count(*) from public.campagne where slug in ('expi1', 'expi2', 'expi3', 'expi4') and publiee_le is not null), 0::bigint, 'rien n''est publié');
select is((select count(*) from public.classement where campagne_id in (select id from public.campagne where slug in ('expi1', 'expi2', 'expi3', 'expi4'))), 0::bigint,
  'aucune ligne de classement');
select is((select count(*) from public.depot where participation_id in (select id from public.participation where campagne_id = current_setting('t.e3')::uuid)), 1::bigint,
  'les lignes de dépôt restent : seul le code part');

-- Chemins rendus : e8, à venir, expirée à la main (la suppression du compte du Boss n'attend pas l'échéance, story 6.4).
set local role service_role;
select is((select array(select unnest(public.expirer_campagne(current_setting('t.e8')::uuid)) order by 1)),
  array(select x from unnest(array[
    current_setting('t.e8') || '/99300000-0000-4000-8000-0000000000f6/99300000-0000-4000-8000-000000000006.zip',
    current_setting('t.e8') || '/99300000-0000-4000-8000-0000000000f6/99300000-0000-4000-8000-000000000006.filtre.zip',
    current_setting('t.e8') || '/99300000-0000-4000-8000-0000000000f7/99300000-0000-4000-8000-000000000007.zip']) x order by 1),
  'les zips, l''archive filtrée et le zip de la réception sont rendus');
select is(public.expirer_campagne(current_setting('t.e8')::uuid), null, 'déjà expirée : null, rien à effacer deux fois');
select is(public.expirer_campagne(current_setting('t.e6')::uuid), null, 'une campagne publiée ne s''expire pas');
select is(public.expirer_campagne(gen_random_uuid()), null, 'campagne inconnue : null');
reset role;

-- RPC refusées sur une campagne expirée (e4 : prete avant son expiration) : Boss.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99300000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select throws_ok($$select public.publier_campagne(current_setting('t.e4')::uuid)$$, null, null, 'expirée : le Boss ne publie pas');
select throws_ok($$select public.verrouiller_votes(current_setting('t.e4')::uuid)$$, null, null, 'expirée : le Boss ne verrouille pas');
select throws_ok($$select public.voter(current_setting('t.e4')::uuid, '99300000-0000-4000-8000-0000000000f3', 5, null)$$, null, null, 'expirée : le Boss ne vote pas');
select throws_ok($$select public.ouvrir_campagne(current_setting('t.e4')::uuid)$$, null, null, 'expirée : le Boss ne l''ouvre pas');
select throws_ok($$select public.regenerer_invitation(current_setting('t.e4')::uuid)$$, null, null, 'expirée : pas de nouveau lien');
select throws_ok($$select public.progression_deliberation(current_setting('t.e4')::uuid)$$, '42501', 'Campagne introuvable.', 'expirée : pas de progression');
select throws_ok($$select public.estimer_pire_cas(current_setting('t.e4')::uuid)$$, '42501', 'Campagne introuvable.', 'expirée : pas d''estimation');
select is((select count(*) from public.depots_du_boss(current_setting('t.e4')::uuid)), 0::bigint, 'expirée : aucun dépôt rendu au Boss');
-- Candidat.
select set_config('request.jwt.claims', '{"sub":"99300000-0000-4000-8000-0000000000c4","role":"authenticated"}', true);
select throws_ok($$select public.se_desinscrire(current_setting('t.e4')::uuid)$$, 'CT404', null, 'expirée : le candidat ne se désinscrit pas');
select throws_ok($$select public.peut_deposer(current_setting('t.e4')::uuid)$$, 'CT404', null, 'expirée : le candidat ne dépose pas');
select throws_ok($$select public.retirer_depot(current_setting('t.e4')::uuid)$$, 'CT404', null, 'expirée : le candidat ne retire pas');
-- Le Boss d'une campagne expirée en crée une nouvelle : elle n'est plus active.
select set_config('request.jwt.claims', '{"sub":"99300000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select lives_ok($$select public.creer_campagne('Encore', 'Thème', 'Brief', array['Go'], 'publique', 'juge', 5,
  now() + interval '1 day', now() + interval '5 days', now() + interval '10 days')$$, 'le Boss d''une campagne expirée en crée une nouvelle');
reset role;

-- E-mail d'expiration : e1 à e4 et e8, pas e7 (creer_campagne).
set local role service_role;
select set_eq($$select * from public.expirations_a_prevenir()$$,
  format('values (%L::uuid), (%L::uuid), (%L::uuid), (%L::uuid), (%L::uuid)', current_setting('t.e1'), current_setting('t.e2'), current_setting('t.e3'),
    current_setting('t.e4'), current_setting('t.e8')), 'les campagnes expirées par le cron ou à la main sont à prévenir, pas celle de creer_campagne');
select is(public.reserver_envoi(current_setting('t.e4')::uuid, 'expiration'),
  jsonb_build_object('slug', 'expi4', 'titre', 'Titre 4', 'boss', 'b4@example.org', 'candidats', jsonb_build_array('c4@example.org')),
  'la réservation rend l''adresse du Boss et celles des participants inscrits avec adresse (ni retiré, ni sans adresse)');
select is(public.reserver_envoi(current_setting('t.e4')::uuid, 'expiration'), null, 'rejouée : rien, la marque est posée (pas de doublon)');
select is(public.reserver_envoi(current_setting('t.e5')::uuid, 'expiration'), null, 'campagne non expirée : rien à réserver');
select throws_ok($$select public.reserver_envoi(current_setting('t.e4')::uuid, 'inconnu')$$, 'P0001', 'Envoi inconnu.', 'type d''envoi inconnu : refusé');
reset role;

select * from finish();
rollback;
