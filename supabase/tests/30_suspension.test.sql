-- Suspendre et rétablir un compte (story 7.3, FR4, FR31) : droits de suspendre_compte et retablir_compte par rôle (visiteur, service,
-- membre, admin suspendu, admin), effets (état, ligne moderation, campagnes non publiées du Boss expirées, publiée intacte, expirée qui
-- le reste au rétablissement), compte suspendu refusé à la création, l'inscription et le dépôt.
-- A admin, S admin suspendu, B Boss (une seule campagne active par Boss : s1 ouverte, s2 publiée, s3 expirée), G et M Boss d'une
-- campagne ouverte chacun (s4, s5) ; B est inscrit à s4. Le brouillon et la délibération suivent le même chemin dans expirer_campagne (test 23).
begin;
create extension if not exists pgtap with schema extensions;
select plan(37);

insert into auth.users (id, email) values
  ('30000000-0000-4000-8000-00000000000a', 'a@example.org'), ('30000000-0000-4000-8000-000000000005', 's@example.org'),
  ('30000000-0000-4000-8000-00000000000b', 'b@example.org'), ('30000000-0000-4000-8000-00000000000c', 'g@example.org'),
  ('30000000-0000-4000-8000-00000000000d', 'm@example.org');
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, role, etat) values
  ('30000000-0000-4000-8000-00000000000a', '3001', 'susp_a', now(), '2026-11-25', now(), 'admin', 'actif'),
  ('30000000-0000-4000-8000-000000000005', '3002', 'susp_s', now(), '2026-11-25', now(), 'admin', 'suspendu'),
  ('30000000-0000-4000-8000-00000000000b', '3003', 'susp_b', now(), '2026-11-25', now(), 'membre', 'actif'),
  ('30000000-0000-4000-8000-00000000000c', '3004', 'susp_g', now(), '2026-11-25', now(), 'membre', 'actif'),
  ('30000000-0000-4000-8000-00000000000d', '3005', 'susp_m', now(), '2026-11-25', now(), 'membre', 'actif');
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select 'susp' || n, case n when 4 then '30000000-0000-4000-8000-00000000000c'::uuid when 5 then '30000000-0000-4000-8000-00000000000d'::uuid
    when 1 then '30000000-0000-4000-8000-00000000000b'::uuid end,
  'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10,
  now() - interval '1 day', now() + interval '3 days', now() + interval '5 days'
from generate_series(1, 5) n;
update public.campagne set statut = 'ouverte' where slug in ('susp1', 'susp2', 'susp3', 'susp4', 'susp5');
update public.campagne set statut = 'deliberation' where slug = 'susp2';
update public.campagne set statut = 'prete' where slug = 'susp2';
update public.campagne set statut = 'publiee', publiee_le = now() where slug = 'susp2';
update public.campagne set statut = 'expiree' where slug = 'susp3';
-- s2 et s3 sont insérées sans Boss (une seule campagne non publiée par Boss), puis rendues à B une fois hors d'état actif.
update public.campagne set boss_id = '30000000-0000-4000-8000-00000000000b' where slug in ('susp2', 'susp3');
select set_config('t.s' || substr(slug, 5), id::text, true) from public.campagne where slug like 'susp%';
insert into public.participation (campagne_id, compte_id, etat, connaissance_envoi_le)
values (current_setting('t.s4')::uuid, '30000000-0000-4000-8000-00000000000b', 'inscrit', now());

-- Droits.
select is(has_function_privilege('authenticated', 'public.suspendre_compte(uuid, text)', 'execute')
  and has_function_privilege('authenticated', 'public.retablir_compte(uuid, text)', 'execute'), true, 'authenticated exécute les deux fonctions');
select is_empty($$
  select r, f from unnest(array['anon', 'service_role']) r, unnest(array['public.suspendre_compte(uuid, text)', 'public.retablir_compte(uuid, text)']) f
  where has_function_privilege(r, f, 'execute')
$$, 'ni anon ni le rôle de service ne les exécutent');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name in ('suspendre_compte', 'retablir_compte')$$,
  'PUBLIC ne les exécute pas');

-- Refus : visiteur, service, membre, admin suspendu ---------------------------------------------------------------
set local role anon;
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, '42501', null, 'le visiteur ne suspend personne');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, '42501', null, 'le visiteur ne rétablit personne');
reset role;
set local role service_role;
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, '42501', null, 'le rôle de service ne suspend personne');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, '42501', null, 'le rôle de service ne rétablit personne');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-00000000000d","role":"authenticated"}';
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'le membre ne suspend personne');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-000000000005', 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'le membre ne rétablit personne');
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-000000000005","role":"authenticated"}';
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'l''admin suspendu ne suspend personne');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-000000000005', 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'ni ne se rétablit lui-même');
reset role;
select is((select etat from public.compte where pseudo = 'susp_b'), 'actif', 'les refus n''ont rien changé');
select is_empty('select 1 from public.moderation', 'et n''ont écrit aucune ligne de modération');

-- Suspension refusée par l'admin : motif, soi-même, inconnu, déjà suspendu ---------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-00000000000a","role":"authenticated"}';
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', '  ')$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif blanc refusé');
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000b', repeat('x', 501))$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif trop long refusé');
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-00000000000a', 'Motif')$$, 'P0001', 'Tu ne peux pas suspendre ton propre compte.', 'l''admin ne se suspend pas');
select throws_ok($$select public.suspendre_compte(gen_random_uuid(), 'Motif')$$, 'P0001', 'Compte introuvable.', 'compte inconnu refusé');
select throws_ok($$select public.suspendre_compte('30000000-0000-4000-8000-000000000005', 'Motif')$$, 'P0001', 'Seul un compte actif se suspend.', 'un compte déjà suspendu ne se suspend pas');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, 'P0001', 'Seul un compte suspendu se rétablit.', 'un compte actif ne se rétablit pas');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-00000000000b', '')$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'rétablir demande un motif');

-- Suspension de B ---------------------------------------------------------------------------------------------------------
select is(public.suspendre_compte('30000000-0000-4000-8000-00000000000b', ' Code copié sans droit '), 'b@example.org', 'la suspension rend l''adresse');
reset role;
select is((select etat from public.compte where pseudo = 'susp_b'), 'suspendu', 'B est suspendu');
select results_eq($$select action, compte_id, campagne_id, motif from public.moderation$$,
  $$values ('suspension', '30000000-0000-4000-8000-00000000000b'::uuid, null::uuid, 'Code copié sans droit')$$, 'une ligne de modération, motif rogné');
select results_eq($$select slug, statut from public.campagne where boss_id = '30000000-0000-4000-8000-00000000000b' order by slug$$,
  $$values ('susp1', 'expiree'), ('susp2', 'publiee'), ('susp3', 'expiree')$$,
  'l''ouverte expire, la publiée reste publiée, l''expirée reste expirée');
select is((select statut from public.campagne where slug = 'susp4'), 'ouverte', 'la campagne d''un autre Boss est intacte');
set local role service_role;
select results_eq($$select * from public.expirations_a_prevenir() order by 1$$,
  $$select unnest(array[current_setting('t.s1')::uuid, current_setting('t.s3')::uuid]) order by 1$$, 'les e-mails d''expiration sont à prévenir par le cron');
reset role;

-- Compte suspendu : refusé à créer, s'inscrire, déposer ------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-00000000000b","role":"authenticated"}';
select is(public.compte_actif(), false, 'B n''est plus actif');
select throws_ok($$select public.creer_campagne('T', 'T', 'B', array['Go'], 'publique', 'juge', 5, now() + interval '1 day', now() + interval '2 days', now() + interval '3 days')$$,
  'P0001', 'Seul un compte actif crée une campagne.', 'un compte suspendu ne crée pas');
select throws_ok($$select public.sinscrire(current_setting('t.s5')::uuid, true)$$, 'P0001', 'Ton compte n''est pas actif.', 'un compte suspendu ne s''inscrit pas');
select throws_ok($$select public.peut_deposer(current_setting('t.s4')::uuid)$$, 'P0001', 'Ton compte n''est pas actif.', 'un compte suspendu ne dépose pas');
select throws_ok($$select public.retablir_compte('30000000-0000-4000-8000-00000000000b', 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'un compte suspendu ne se rétablit pas lui-même');
reset role;

-- Rétablissement ------------------------------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-00000000000a","role":"authenticated"}';
select is(public.retablir_compte('30000000-0000-4000-8000-00000000000b', 'Erreur de ma part'), 'b@example.org', 'le rétablissement rend l''adresse');
reset role;
select is((select etat from public.compte where pseudo = 'susp_b'), 'actif', 'B est de nouveau actif');
select results_eq($$select action, motif from public.moderation order by cree_le, action desc$$,
  $$values ('suspension', 'Code copié sans droit'), ('retablissement', 'Erreur de ma part')$$, 'une seconde ligne de modération');
select results_eq($$select slug, statut from public.campagne where boss_id = '30000000-0000-4000-8000-00000000000b' order by slug$$,
  $$values ('susp1', 'expiree'), ('susp2', 'publiee'), ('susp3', 'expiree')$$, 'les campagnes expirées le restent');
set local role authenticated;
set local request.jwt.claims = '{"sub":"30000000-0000-4000-8000-00000000000b","role":"authenticated"}';
select is(public.compte_actif(), true, 'B peut de nouveau agir');
select lives_ok($$select public.peut_deposer(current_setting('t.s4')::uuid)$$, 'et déposer');
reset role;

select * from finish();
rollback;
