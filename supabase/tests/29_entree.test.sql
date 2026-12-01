-- Faire entrer des comptes (story 7.2, FR38, FR39) : droits de moderation, lister_comptes et faire_entrer par rôle : visiteur, rôle de
-- service, membre actif (B), admin suspendu (S), admin (A). C, D et E sont en liste d'attente, F est suspendu.
begin;
create extension if not exists pgtap with schema extensions;
select plan(47);

insert into auth.users (id, email, last_sign_in_at) values
  ('29000000-0000-4000-8000-00000000000a', 'a@example.org', now()),
  ('29000000-0000-4000-8000-00000000000b', 'b@example.org', null),
  ('29000000-0000-4000-8000-00000000000c', 'Cora@example.org', null),
  ('29000000-0000-4000-8000-00000000000d', 'd@example.org', null),
  ('29000000-0000-4000-8000-00000000000e', 'e@example.org', null),
  ('29000000-0000-4000-8000-00000000000f', 'f@example.org', null),
  ('29000000-0000-4000-8000-000000000005', 's@example.org', null);
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, role, etat, cree_le) values
  ('29000000-0000-4000-8000-00000000000a', '9001', 'admin_a', now(), '2026-11-25', now(), 'admin', 'actif', now() - interval '9 days'),
  ('29000000-0000-4000-8000-00000000000b', '9002', 'membre_b', now(), '2026-11-25', now(), 'membre', 'actif', now() - interval '8 days'),
  ('29000000-0000-4000-8000-00000000000c', '9003', 'attente_c', now(), '2026-11-25', now(), 'membre', 'en_attente', now() - interval '3 days'),
  ('29000000-0000-4000-8000-00000000000d', '9004', 'attente_d', now(), '2026-11-25', now(), 'membre', 'en_attente', now() - interval '5 days'),
  ('29000000-0000-4000-8000-00000000000e', '9005', 'attente_e', now(), '2026-11-25', now(), 'membre', 'en_attente', now() - interval '1 day'),
  ('29000000-0000-4000-8000-00000000000f', '9006', 'suspendu_f', now(), '2026-11-25', now(), 'membre', 'suspendu', now() - interval '7 days'),
  ('29000000-0000-4000-8000-000000000005', '9007', 'admin_s', now(), '2026-11-25', now(), 'admin', 'suspendu', now() - interval '6 days');

-- Droits de moderation et des deux fonctions ------------------------------------------------------
select is(c.relrowsecurity, true, 'RLS activée sur moderation') from pg_class c where c.oid = 'public.moderation'::regclass;
select is_empty($$
  select r from unnest(array['anon', 'authenticated', 'service_role']) r
  where has_table_privilege(r, 'public.moderation', 'select,insert,update,delete,truncate,references,trigger')
$$, 'aucun droit sur moderation, pas même du rôle de service');
select is_empty($$select 1 from pg_policies where tablename = 'moderation'$$, 'moderation : aucune politique');
select is(has_function_privilege('authenticated', 'public.lister_comptes(text, text)', 'execute')
  and has_function_privilege('authenticated', 'public.faire_entrer(uuid[], text)', 'execute'), true, 'authenticated exécute lister_comptes et faire_entrer');
select is_empty($$
  select r, f from unnest(array['anon', 'service_role']) r, unnest(array['public.lister_comptes(text, text)', 'public.faire_entrer(uuid[], text)']) f
  where has_function_privilege(r, f, 'execute')
$$, 'ni anon ni le rôle de service ne les exécutent');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name in ('lister_comptes', 'faire_entrer')$$,
  'PUBLIC ne les exécute pas');

-- Contrainte de cible : un compte pour entree, une campagne pour blocage, jamais les deux ni aucun.
select throws_ok($$insert into public.moderation (action, compte_id, motif) values ('blocage', '29000000-0000-4000-8000-00000000000c', 'x')$$,
  '23514', null, 'un blocage ne vise pas un compte');
select throws_ok($$insert into public.moderation (action, motif) values ('entree', 'x')$$, '23514', null, 'une entrée sans cible est refusée');
select throws_ok($$insert into public.moderation (action, compte_id, motif) values ('entree', '29000000-0000-4000-8000-00000000000c', '')$$,
  '23514', null, 'un motif vide est refusé');

-- Refus : visiteur, service, membre, admin suspendu ---------------------------------------------------------------
set local role anon;
select throws_ok($$select * from public.lister_comptes()$$, '42501', null, 'le visiteur ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Bienvenue')$$, '42501', null, 'le visiteur ne fait entrer personne');
reset role;
set local role service_role;
select throws_ok($$select * from public.lister_comptes()$$, '42501', null, 'le rôle de service ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Bienvenue')$$, '42501', null, 'le rôle de service ne fait entrer personne');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000b","role":"authenticated"}';
select throws_ok($$select * from public.lister_comptes()$$, 'P0001', 'Réservé à l''administration.', 'le membre ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Bienvenue')$$, 'P0001', 'Réservé à l''administration.', 'le membre ne fait entrer personne');
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-000000000005","role":"authenticated"}';
select throws_ok($$select * from public.lister_comptes()$$, 'P0001', 'Réservé à l''administration.', 'l''admin suspendu ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Bienvenue')$$, 'P0001', 'Réservé à l''administration.', 'ni ne fait entrer');
select throws_ok($$select * from public.lister_comptes('actif')$$, 'P0001', 'Réservé à l''administration.', 'l''admin suspendu ne filtre pas non plus');
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000c","role":"authenticated"}';
select throws_ok($$select * from public.lister_comptes()$$, 'P0001', 'Réservé à l''administration.', 'un compte en attente ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Bienvenue')$$, 'P0001', 'Réservé à l''administration.', 'un compte en attente ne se fait pas entrer lui-même');
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000f","role":"authenticated"}';
select throws_ok($$select * from public.lister_comptes()$$, 'P0001', 'Réservé à l''administration.', 'un membre suspendu ne liste pas les comptes');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000f']::uuid[], 'Bienvenue')$$, 'P0001', 'Réservé à l''administration.', 'un membre suspendu ne se fait pas entrer lui-même');
reset role;
select is((select count(*) from public.compte where etat = 'en_attente'), 3::bigint, 'les refus n''ont fait entrer personne');
select is_empty('select 1 from public.moderation', 'et n''ont écrit aucune ligne de modération');

-- lister_comptes par l'admin -----------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000a","role":"authenticated"}';
select results_eq($$select pseudo from public.lister_comptes()$$,
  $$values ('attente_d'), ('attente_c'), ('attente_e'), ('admin_a'), ('membre_b'), ('suspendu_f'), ('admin_s')$$,
  'la liste d''attente d''abord, dans l''ordre d''arrivée, puis les autres');
select results_eq($$select pseudo from public.lister_comptes('suspendu') order by 1$$, $$values ('admin_s'), ('suspendu_f')$$, 'filtre par état');
select results_eq($$select pseudo from public.lister_comptes(null, 'CORA')$$, $$values ('attente_c')$$, 'recherche par e-mail, sans casse');
select results_eq($$select pseudo from public.lister_comptes(null, 'membre_')$$, $$values ('membre_b')$$, 'recherche par pseudo');
select is_empty($$select 1 from public.lister_comptes(null, '%')$$, '% n''est pas un joker');
select is((select email from public.lister_comptes(null, 'membre_b')), 'b@example.org', 'l''e-mail est rendu');
select is((select derniere_connexion is not null from public.lister_comptes(null, 'admin_a')), true, 'la dernière connexion est rendue');
select throws_ok($$select * from public.lister_comptes('inconnu')$$, 'P0001', 'État inconnu.', 'état inconnu refusé');

-- faire_entrer : entrées refusées --------------------------------------------------------------------------------
select throws_ok($$select * from public.faire_entrer(null, 'Bienvenue')$$, 'P0001', 'Choisis de 1 à 50 comptes.', 'aucune liste refusée');
select throws_ok($$select * from public.faire_entrer('{}'::uuid[], 'Bienvenue')$$, 'P0001', 'Choisis de 1 à 50 comptes.', 'liste vide refusée');
select throws_ok($$select * from public.faire_entrer(array(select gen_random_uuid() from generate_series(1, 51)), 'Bienvenue')$$, 'P0001',
  'Choisis de 1 à 50 comptes.', '51 comptes refusés');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], '  ')$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif blanc refusé');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], repeat('x', 501))$$, 'P0001',
  'Le motif fait 1 à 500 caractères.', 'motif trop long refusé');

-- faire_entrer : C et D entrent, F (suspendu), B (actif) et un inconnu sont ignorés ------------------------------------------
select results_eq($$select compte, email from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c', '29000000-0000-4000-8000-00000000000d',
  '29000000-0000-4000-8000-00000000000f', '29000000-0000-4000-8000-00000000000b', gen_random_uuid()]::uuid[], ' Bienvenue ') order by 1$$,
  $$values ('29000000-0000-4000-8000-00000000000c'::uuid, 'Cora@example.org'), ('29000000-0000-4000-8000-00000000000d'::uuid, 'd@example.org')$$,
  'seuls les comptes en attente entrent, avec leur adresse');
reset role;
select results_eq($$select pseudo, etat, entree_prevenue_le is not null from public.compte where pseudo ~ '^(attente|suspendu|membre)_' order by pseudo$$,
  $$values ('attente_c', 'actif', true), ('attente_d', 'actif', true), ('attente_e', 'en_attente', false), ('membre_b', 'actif', false), ('suspendu_f', 'suspendu', false)$$,
  'C et D passent actifs et sont réservés ; E, B et F ne bougent pas');
select results_eq($$select action, compte_id, campagne_id, motif from public.moderation order by compte_id$$,
  $$values ('entree', '29000000-0000-4000-8000-00000000000c'::uuid, null::uuid, 'Bienvenue'), ('entree', '29000000-0000-4000-8000-00000000000d'::uuid, null::uuid, 'Bienvenue')$$,
  'une ligne de modération par compte entré, motif rogné');
set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000a","role":"authenticated"}';
select is_empty($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000c']::uuid[], 'Encore')$$, 'rejouer ne fait entrer personne');
reset role;
select is((select count(*) from public.moderation), 2::bigint, 'et n''écrit aucune ligne de plus');

-- Pseudo figé, droits d'un compte entré ----------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-00000000000c","role":"authenticated"}';
select throws_ok($$select public.changer_pseudo('nouveau_c')$$, 'P0001', 'Ton pseudo ne se change plus : il est figé une fois ton compte actif.', 'le pseudo d''un compte entré est figé');
select is(public.compte_actif(), true, 'le compte entré est actif');
select throws_ok($$select * from public.faire_entrer(array['29000000-0000-4000-8000-00000000000e']::uuid[], 'Moi')$$, 'P0001', 'Réservé à l''administration.', 'un compte entré n''est pas admin pour autant');
reset role;
select is((select count(*) from public.moderation), 2::bigint, 'moderation intacte');

-- La ligne part avec le compte.
delete from auth.users where id = '29000000-0000-4000-8000-00000000000d';
select is((select count(*) from public.moderation where compte_id = '29000000-0000-4000-8000-00000000000d'), 0::bigint, 'la modération part avec le compte supprimé');

select * from finish();
rollback;
