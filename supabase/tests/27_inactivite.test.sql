-- Comptes inactifs (story 6.5, FR34, AD-11, AD-12) : droits ; avertissement à plus de 24 mois sans connexion (en_attente compris, bornes,
-- une seule marque, compte sans adresse) ; suppression à plus de 30 jours après la marque sans connexion depuis ; reconnexion après la
-- marque : jamais supprimé, marque remise à nul ; lots de 50 au plus.
-- Comptes : i1 (25 mois), i2 (23 mois et 29 jours), i3 (en_attente, 30 mois), i4 (30 mois, sans adresse), i5 (prévenu depuis 31 jours,
-- sans connexion), i6 (prévenu depuis 29 jours), i7 (prévenu depuis 31 jours, reconnecté il y a 10 jours), i8 (actif, connecté hier).
begin;
create extension if not exists pgtap with schema extensions;
select plan(22);

insert into auth.users (id, email, last_sign_in_at)
select ('99500000-0000-4000-8000-0000000000' || h)::uuid, 'i' || n || '@example.org', now() - d
from (values ('a1', 1, interval '25 months'), ('a2', 2, interval '23 months 29 days'), ('a3', 3, interval '30 months'), ('a4', 4, interval '30 months'),
  ('a5', 5, interval '26 months'), ('a6', 6, interval '26 months'), ('a7', 7, interval '26 months'), ('a8', 8, interval '1 day')) v(h, n, d);
update auth.users set email = null where id = '99500000-0000-4000-8000-0000000000a4';
update auth.users set last_sign_in_at = now() - interval '10 days' where id = '99500000-0000-4000-8000-0000000000a7';
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat, prevenu_inactivite_le)
select ('99500000-0000-4000-8000-0000000000' || h)::uuid, '995' || h, 'inac_' || h, now(), '2026-11-25', now(), e, p
from (values ('a1', 'actif', null::timestamptz), ('a2', 'actif', null), ('a3', 'en_attente', null), ('a4', 'actif', null),
  ('a5', 'actif', now() - interval '31 days'), ('a6', 'actif', now() - interval '29 days'), ('a7', 'actif', now() - interval '31 days'),
  ('a8', 'actif', null)) v(h, e, p);

-- Droits.
select is_empty($$
  select f, r from unnest(array['public.reserver_inactivite(uuid)', 'public.inactifs_a_prevenir()', 'public.inactifs_a_supprimer()',
    'public.reinitialiser_inactivite()']) f, unnest(array['anon', 'authenticated']) r where has_function_privilege(r, f, 'execute')
$$, 'anon et authenticated n''exécutent aucune fonction d''inactivité');
select ok(has_function_privilege('service_role', 'public.reserver_inactivite(uuid)', 'execute')
  and has_function_privilege('service_role', 'public.inactifs_a_prevenir()', 'execute')
  and has_function_privilege('service_role', 'public.inactifs_a_supprimer()', 'execute')
  and has_function_privilege('service_role', 'public.reinitialiser_inactivite()', 'execute'), 'le rôle de service les exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
  and routine_name in ('reserver_inactivite', 'inactifs_a_prevenir', 'inactifs_a_supprimer', 'reinitialiser_inactivite')$$, 'PUBLIC n''en exécute aucune');

-- Reconnexion après la marque : la marque de a7 est remise à nul, les autres restent.
set local role service_role;
select is(public.reinitialiser_inactivite(), 1, 'une marque remise à nul : le compte reconnecté après elle');
select is(public.reinitialiser_inactivite(), 0, 'rejouée : rien');
reset role;
select is((select count(*) from public.compte where id = '99500000-0000-4000-8000-0000000000a7' and prevenu_inactivite_le is null), 1::bigint, 'a7 n''est plus marqué');
select is((select count(*) from public.compte where id in ('99500000-0000-4000-8000-0000000000a5', '99500000-0000-4000-8000-0000000000a6') and prevenu_inactivite_le is not null),
  2::bigint, 'a5 et a6, sans connexion depuis leur marque, la gardent');

-- À prévenir : plus de 24 mois, en_attente compris ; a2 (23 mois et 29 jours), a7 (reconnecté), a8 et les déjà prévenus non.
set local role service_role;
select set_eq($$select * from public.inactifs_a_prevenir()$$,
  $$values ('99500000-0000-4000-8000-0000000000a1'::uuid), ('99500000-0000-4000-8000-0000000000a3'), ('99500000-0000-4000-8000-0000000000a4')$$,
  'à prévenir : a1, a3 (en attente) et a4 ; ni a2 (borne), ni les reconnectés, ni les déjà prévenus');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a1'), 'i1@example.org', 'la réservation rend l''adresse du compte');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a1'), null, 'rejouée : rien, la marque est posée (pas de doublon)');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a3'), 'i3@example.org', 'compte en attente : prévenu aussi');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a4'), null, 'sans adresse : rien à envoyer');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a2'), null, 'moins de 24 mois : rien');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a8'), null, 'connecté hier : rien');
select is(public.reserver_inactivite('99500000-0000-4000-8000-0000000000a5'), null, 'déjà prévenu : rien');
select is_empty($$select * from public.inactifs_a_prevenir()$$, 'plus personne à prévenir');
reset role;
select is((select count(*) from public.compte where id in ('99500000-0000-4000-8000-0000000000a1', '99500000-0000-4000-8000-0000000000a3',
  '99500000-0000-4000-8000-0000000000a4') and prevenu_inactivite_le is not null), 3::bigint, 'marques posées, celle du compte sans adresse comprise');
select is((select count(*) from public.compte where id in ('99500000-0000-4000-8000-0000000000a2', '99500000-0000-4000-8000-0000000000a8') and prevenu_inactivite_le is not null),
  0::bigint, 'a2 et a8 non marqués');

-- À supprimer : prévenu depuis plus de 30 jours, sans connexion depuis (a5 seul) ; a6 (29 jours) et a7 (reconnecté) non.
-- La marque de a1, a3 et a4 est d'aujourd'hui : trop récente.
set local role service_role;
select set_eq($$select * from public.inactifs_a_supprimer()$$, $$values ('99500000-0000-4000-8000-0000000000a5'::uuid)$$,
  'à supprimer : a5 seul, prévenu depuis plus de 30 jours sans connexion depuis');
select is(public.supprimer_compte('99500000-0000-4000-8000-0000000000a5'), '{}'::text[], 'a5 : supprimer_compte (règles de la story 6.4)');
reset role;
-- Un compte reconnecté après sa marque n'est jamais listé, même longtemps après.
update public.compte set prevenu_inactivite_le = now() - interval '90 days' where id = '99500000-0000-4000-8000-0000000000a6';
update auth.users set last_sign_in_at = now() - interval '1 day' where id = '99500000-0000-4000-8000-0000000000a6';
set local role service_role;
select is_empty($$select * from public.inactifs_a_supprimer() i where i = '99500000-0000-4000-8000-0000000000a6'$$, 'reconnecté après sa marque : pas supprimé');
reset role;

-- Lot de 50 au plus.
insert into auth.users (id, email, last_sign_in_at)
select gen_random_uuid(), 'lot' || n || '@example.org', now() - interval '40 months' from generate_series(1, 60) n;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select id, 'lot' || email, 'lot_' || left(id::text, 8), now(), '2026-11-25', now(), 'actif' from auth.users where email like 'lot%@example.org';
set local role service_role;
select is((select count(*) from public.inactifs_a_prevenir()), 50::bigint, 'au plus 50 comptes à prévenir par passage');
reset role;

select * from finish();
rollback;
