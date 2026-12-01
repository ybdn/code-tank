-- Rappel du Boss 3 jours avant l'échéance (story 6.2, FR33, AD-12) : reserver_envoi 'rappel' et rappels_a_prevenir. Une réservation
-- par campagne, étape lancer / deliberation / voter / publier selon l'état, rien pour une campagne trop lointaine, échue, brouillon,
-- publiée, bloquée ou dont le Boss n'a pas d'adresse. Boss b1 à b11, une campagne chacun (ra à rk).
begin;
create extension if not exists pgtap with schema extensions;
select plan(23);

insert into auth.users (id, email)
select ('99400000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9', 'ba', 'bb', 'c1']) h;
update auth.users set email = null where id = '99400000-0000-4000-8000-0000000000bb';
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99400000-0000-4000-8000-0000000000' || h)::uuid, '994' || h, 'rapp_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9', 'ba', 'bb', 'c1']) h;
-- r1 ouverte, r2 deliberation, r3 prete juge, r4 prete juge verrouillé, r5 prete joueur : tous à moins de 3 jours (2 jours).
-- r6 trop lointaine (5 jours), r7 brouillon, r8 bloquée, r9 échue, ra publiée, rb sans adresse du Boss.
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select 'rapp' || n, ('99400000-0000-4000-8000-0000000000b' || n)::uuid, 'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique',
  case when n = '5' then 'joueur' else 'juge' end, 10, now() - interval '10 days', now() - interval '1 hour',
  case when n = '6' then now() + interval '5 days' when n = '9' then now() - interval '1 minute' else now() + interval '2 days' end
from unnest(array['1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b']) n;
update public.campagne set statut = 'ouverte' where slug in ('rapp1', 'rapp2', 'rapp3', 'rapp4', 'rapp5', 'rapp6', 'rapp8', 'rapp9', 'rappa', 'rappb');
update public.campagne set statut = 'deliberation' where slug in ('rapp2', 'rapp3', 'rapp4', 'rapp5', 'rappa');
update public.campagne set statut = 'prete' where slug in ('rapp3', 'rapp4', 'rapp5', 'rappa');
update public.campagne set statut = 'publiee', publiee_le = now() where slug = 'rappa';
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'rapp8';
select set_config('t.r' || substr(slug, 5), id::text, true) from public.campagne where slug like 'rapp%';
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
values ('99400000-0000-4000-8000-0000000000f4', current_setting('t.r4')::uuid, '99400000-0000-4000-8000-0000000000c1', now());
insert into public.vote_boss (participation_id, note, verrouille_le) values ('99400000-0000-4000-8000-0000000000f4', 7, now());

-- Droits : mêmes que reserver_envoi (04 et 23 les couvrent) ; rappels_a_prevenir est fermée aux clients.
select is(has_function_privilege('authenticated', 'public.rappels_a_prevenir()', 'execute') or has_function_privilege('anon', 'public.rappels_a_prevenir()', 'execute'),
  false, 'anon et authenticated n''exécutent pas rappels_a_prevenir');

set local role service_role;
select set_eq($$select * from public.rappels_a_prevenir()$$,
  format('values (%L::uuid), (%L::uuid), (%L::uuid), (%L::uuid), (%L::uuid)', current_setting('t.r1'), current_setting('t.r2'), current_setting('t.r3'),
    current_setting('t.r4'), current_setting('t.r5')), 'à prévenir : ouverte, deliberation et prete à moins de 3 jours, ni lointaine, ni brouillon, ni bloquée, ni échue, ni publiée, ni sans adresse');
select is(public.reserver_envoi(current_setting('t.r1')::uuid, 'rappel') ->> 'etape', 'lancer', 'ouverte : lancer la délibération');
select is(public.reserver_envoi(current_setting('t.r2')::uuid, 'rappel') ->> 'etape', 'deliberation', 'deliberation : suivre la délibération');
select is(public.reserver_envoi(current_setting('t.r3')::uuid, 'rappel') ->> 'etape', 'voter', 'prete, Boss juge sans vote verrouillé : voter et verrouiller');
select is(public.reserver_envoi(current_setting('t.r4')::uuid, 'rappel') ->> 'etape', 'publier', 'prete, Boss juge dont les votes sont verrouillés : publier');
select is(public.reserver_envoi(current_setting('t.r5')::uuid, 'rappel') ->> 'etape', 'publier', 'prete, Boss joueur : publier');
reset role;
select is((select count(*) from public.campagne where slug like 'rapp%' and rappel_prevenu_le is not null), 5::bigint, 'rappel_prevenu_le posée sur les cinq campagnes réservées, aucune autre');
set local role service_role;
select is(public.reserver_envoi(current_setting('t.r1')::uuid, 'rappel'), null, 'rejoué : rien, une seule fois par campagne');
select is_empty($$select * from public.rappels_a_prevenir()$$, 'plus rien à prévenir');
select is(public.reserver_envoi(current_setting('t.r6')::uuid, 'rappel'), null, 'échéance dans 5 jours : trop tôt');
select is(public.reserver_envoi(current_setting('t.r7')::uuid, 'rappel'), null, 'brouillon : pas de rappel');
select is(public.reserver_envoi(current_setting('t.r8')::uuid, 'rappel'), null, 'bloquée : pas de rappel');
select is(public.reserver_envoi(current_setting('t.r9')::uuid, 'rappel'), null, 'échue : trop tard, elle expire');
select is(public.reserver_envoi(current_setting('t.ra')::uuid, 'rappel'), null, 'publiée : rien à faire');
select is(public.reserver_envoi(current_setting('t.rb')::uuid, 'rappel'), null, 'Boss sans adresse : rien à réserver');
reset role;
select is((select count(*) from public.campagne where slug in ('rapp6', 'rapp7', 'rapp8', 'rapp9', 'rappa', 'rappb') and rappel_prevenu_le is not null), 0::bigint,
  'les refus ne posent aucune marque');

-- La réservation rend ce qu'il faut à l'e-mail : slug, titre, adresse du Boss, date des résultats.
update public.campagne set rappel_prevenu_le = null where slug = 'rapp5';
set local role service_role;
select is((public.reserver_envoi(current_setting('t.r5')::uuid, 'rappel') - 'date_resultats'),
  jsonb_build_object('slug', 'rapp5', 'titre', 'Titre 5', 'email', 'b5@example.org', 'etape', 'publier'), 'slug, titre, adresse du Boss, étape');
select is((public.reserver_envoi(current_setting('t.r5')::uuid, 'rappel')), null, 'puis rien');
reset role;
select is((select (date_resultats - now()) between interval '47 hours' and interval '49 hours' from public.campagne where slug = 'rapp5'), true, 'la date est celle des résultats');

-- Une expiration ne pose pas la marque du rappel et inversement.
select is((select count(*) from public.campagne where expiration_prevenue_le is not null and slug like 'rapp%'), 0::bigint, 'le rappel ne touche pas expiration_prevenue_le');
-- Fin de délibération indépendante du rappel : r3 prete, pas encore prévenue de la fin.
set local role service_role;
select isnt(public.reserver_envoi(current_setting('t.r3')::uuid), null, 'le type par défaut reste « fin » : fin_prevenue_le est indépendante de rappel_prevenu_le');
reset role;
select is((select fin_prevenue_le is not null and rappel_prevenu_le is not null from public.campagne where slug = 'rapp3'), true, 'les deux marques coexistent');

select * from finish();
rollback;
