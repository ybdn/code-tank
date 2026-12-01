-- Publication et résultats (story 5.5, SPECS § 7 et § 8, AD-9, AD-12) : droits, publier_campagne (Boss juge verrouillé, Boss joueur,
-- refus), classement ouvert après publication (public, invitation, manipulation jamais publique), vues mon_entretien et rapport
-- (le candidat seul, pour son propre dépôt, jamais un Boss), réservation de l'e-mail de résultats, par rôle.
-- Boss B1 (campagne A, juge, publique), Boss B2 (campagne B, joueur, sur invitation), candidats C1 et C2 (A), C3 (B), autre compte AA.
-- A : d1 de C1 (agents 80, Boss 4, alerte de manipulation, réplique de Sudo masquée), d2 de C2 (agents 70, Boss 9) ; B : d3 de C3 (60).
begin;
create extension if not exists pgtap with schema extensions;
select plan(79);

insert into auth.users (id, email)
select ('99200000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['b1', 'b2', 'c1', 'c2', 'c3', 'aa']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99200000-0000-4000-8000-0000000000' || h)::uuid, '992' || h, 'publ_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'c1', 'c2', 'c3', 'aa']) h;
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats, jeton_invitation)
select s, ('99200000-0000-4000-8000-0000000000' || b)::uuid, 'Titre ' || s, 'Thème', 'Brief', array['Go'], v, r, 10,
  now() - interval '2 days', now() - interval '1 day', now() + interval '5 days', case when v = 'invitation' then repeat('a', 64) end
from (values ('publa', 'b1', 'publique', 'juge'), ('publb', 'b2', 'invitation', 'joueur')) x(s, b, v, r);
update public.campagne set statut = 'ouverte' where slug like 'publ%';
select set_config('t.' || substr(slug, 5), id::text, true) from public.campagne where slug like 'publ%';
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('99200000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.' || c)::uuid, ('99200000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values (1, 'a', 'c1'), (2, 'a', 'c2'), (3, 'b', 'c3')) v(n, c, h);
create temp table notes (n integer, note integer);
insert into notes values (1, 8), (2, 7), (3, 6);
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage,
  alerte_manipulation, presentation, demande, droit_declare_le)
select ('99200000-0000-4000-8000-0000000000d' || n)::uuid, ('99200000-0000-4000-8000-0000000000f' || n)::uuid,
  'aaaaaaaa-0000-4000-8000-00000000000' || n || '/bbbbbbbb-0000-4000-8000-000000000000/cccccccc-0000-4000-8000-000000000000.zip',
  repeat('a', 64), 1, 100, note, n = 1, 'Présentation', case when n = 1 then 'Regardez mes tests' end, now()
from notes;
insert into public.audit (depot_id, jure, statut, resultat, replique_masquee)
select ('99200000-0000-4000-8000-0000000000d' || x.n)::uuid, j.jure, 'termine', jsonb_build_object(
  'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', x.note, 'justification', 'Justification ' || cle,
    'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "Constat"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
  'points_forts', '["Fort"]'::jsonb, 'a_ameliorer', '["Piste"]'::jsonb,
  'manipulation_detectee', jsonb_build_object('detectee', false, 'preuves', '[]'::jsonb),
  'verdict', 'convaincu', 'replique', 'Réplique de ' || j.jure), x.n = 1 and j.jure = 'sudo'
from notes x, (select distinct jure from public.critere) j;
insert into public.vote_boss (participation_id, note, commentaire) values
  ('99200000-0000-4000-8000-0000000000f1', 4, 'Trop court'), ('99200000-0000-4000-8000-0000000000f2', 9, null);

-- Droits.
select is_empty($$
  select r from unnest(array['anon', 'service_role']) r where has_function_privilege(r, 'public.publier_campagne(uuid)', 'execute')
$$, 'anon et le rôle de service n''exécutent pas publier_campagne');
select ok(has_function_privilege('authenticated', 'public.publier_campagne(uuid)', 'execute'), 'authenticated exécute publier_campagne');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
  and routine_name in ('publier_campagne', 'reserver_resultats', 'resultats_a_prevenir')$$, 'PUBLIC n''exécute aucune des trois');
select is_empty($$
  select f, r from unnest(array['public.reserver_resultats(uuid)', 'public.resultats_a_prevenir()']) f, unnest(array['anon', 'authenticated']) r
  where has_function_privilege(r, f, 'execute')
$$, 'anon et authenticated n''exécutent ni reserver_resultats ni resultats_a_prevenir');
select ok(has_function_privilege('service_role', 'public.reserver_resultats(uuid)', 'execute')
  and has_function_privilege('service_role', 'public.resultats_a_prevenir()', 'execute'), 'le rôle de service exécute les deux');
select is_empty($$
  select v, r from unnest(array['public.mon_entretien', 'public.rapport']) v, unnest(array['anon', 'service_role']) r
  where has_table_privilege(r, v, 'select')
$$, 'mon_entretien et rapport : ni anon ni le rôle de service ne les lisent');
select ok(has_table_privilege('authenticated', 'public.mon_entretien', 'select') and has_table_privilege('authenticated', 'public.rapport', 'select'),
  'authenticated lit mon_entretien et rapport');
select ok(has_table_privilege('anon', 'public.classement', 'select'), 'anon lit classement (la vue filtre)');
select is_empty($$
  select relname from pg_class where relname in ('classement', 'mon_entretien', 'rapport') and relnamespace = 'public'::regnamespace
    and reloptions is distinct from array['security_invoker=false']
$$, 'les trois vues sont security_invoker = false (filtre dans la vue)');

-- Délibération : on ne publie pas.
update public.campagne set statut = 'deliberation' where slug like 'publ%';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'P0001', 'On publie une fois la délibération terminée.',
  'délibération : pas de publication');
reset role;
update public.campagne set statut = 'prete' where slug like 'publ%';

-- Prête : rien n'est publié, rien à réserver, aucune lecture des résultats.
set local role service_role;
select is(public.reserver_resultats(current_setting('t.a')::uuid), null, 'prete : rien à réserver');
select is_empty($$select * from public.resultats_a_prevenir()$$, 'prete : rien à prévenir');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select is_empty($$select 1 from public.mon_entretien$$, 'prete : le candidat ne lit pas son entretien');
select is_empty($$select 1 from public.rapport$$, 'prete : le candidat ne lit pas son rapport');
select is_empty($$select 1 from public.classement$$, 'prete : le candidat ne lit pas le classement');
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'CT404', 'Campagne introuvable.', 'candidat : ne publie pas');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
-- Boss juge non verrouillé : 409.
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'P0001', 'Verrouille tes votes avant de publier.',
  'Boss juge sans verrouillage : publication refusée');
select throws_ok($$select public.publier_campagne(current_setting('t.b')::uuid)$$, 'CT404', 'Campagne introuvable.', 'autre Boss : ne publie pas');
reset role;
-- Garde de tête : bloquée ou échue, puis compte non actif.
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'publa';
update public.vote_boss set verrouille_le = now();
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'P0001',
  'Cette campagne est bloquée ou échue : les résultats ne se publient plus.', 'campagne bloquée : pas de publication');
reset role;
update public.campagne set bloquee_le = null, motif_blocage = null where slug = 'publa';
update public.compte set etat = 'suspendu' where id = '99200000-0000-4000-8000-0000000000b1';
set local role authenticated;
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'P0001', 'Ton compte n''est pas actif.', 'compte non actif : pas de publication');
reset role;
update public.compte set etat = 'actif' where id = '99200000-0000-4000-8000-0000000000b1';
set local role anon;
select throws_ok($$select public.publier_campagne(gen_random_uuid())$$, '42501', null, 'visiteur : n''exécute pas publier_campagne');
reset role;
set local role service_role;
select throws_ok($$select public.publier_campagne(gen_random_uuid())$$, '42501', null, 'rôle de service : n''exécute pas publier_campagne');
reset role;

-- Prête, votes verrouillés : le Boss juge lit la manipulation (5.4), et publie.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select manipulation from public.classement where participation_id = '99200000-0000-4000-8000-0000000000f1'), true,
  'prete : le Boss juge lit la manipulation relevée');
select is(public.publier_campagne(current_setting('t.a')::uuid), 'publiee', 'Boss juge verrouillé : publication');
select throws_ok($$select public.publier_campagne(current_setting('t.a')::uuid)$$, 'P0001', 'On publie une fois la délibération terminée.',
  'déjà publiée : refusée');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is(public.publier_campagne(current_setting('t.b')::uuid), 'publiee', 'Boss joueur : publication sans verrouillage');
reset role;
select ok((select publiee_le is not null and statut = 'publiee' from public.campagne where slug = 'publa'), 'publiee_le posée par la base avec le statut');
select is((select count(*) from public.campagne where slug like 'publ%' and statut = 'publiee' and publiee_le is not null), 2::bigint, 'les deux campagnes sont publiées');
select is((select count(*) from public.campagne where slug like 'publ%' and statut <> 'publiee' and publiee_le is not null), 0::bigint, 'publiee_le n''est posée qu''à la publication');

-- Classement après publication : campagne publique ouverte à tous, manipulation jamais publique.
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select is((select count(*) from public.classement where slug = 'publa'), 2::bigint, 'visiteur : classement public de la campagne publique');
select is((select count(*) from public.classement where slug = 'publb'), 0::bigint, 'visiteur : rien de la campagne sur invitation');
select is_empty($$select 1 from public.classement where manipulation is not null$$, 'visiteur : la manipulation ne sort pas');
select results_eq($$select participation_id, pseudo, statut, score_agents, score, rang, decisions from public.classement where slug = 'publa'
    order by rang$$,
  $$values ('99200000-0000-4000-8000-0000000000f2'::uuid, 'publ_c2', 'classe', 70.0, 76.7, 1::bigint, '[]'::jsonb),
    ('99200000-0000-4000-8000-0000000000f1'::uuid, 'publ_c1', 'classe', 80.0, 66.7, 2::bigint, '[]'::jsonb)$$,
  'visiteur : pseudos, scores, rang et décisions');
select is((select jsonb_array_length(notes) from public.classement where participation_id = '99200000-0000-4000-8000-0000000000f1'), 8,
  'visiteur : les huit notes par critère');
select is((select notes -> 0 ->> 'cle' from public.classement where participation_id = '99200000-0000-4000-8000-0000000000f1'), 'reponse_brief',
  'notes du plus lourd critère au plus léger, à poids égal par clé');
select throws_ok($$select * from public.mon_entretien$$, '42501', null, 'visiteur : ne lit pas mon_entretien');
select throws_ok($$select * from public.rapport$$, '42501', null, 'visiteur : ne lit pas rapport');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select is((select count(*) from public.classement where slug = 'publa'), 2::bigint, 'autre compte : classement de la campagne publique');
select is((select count(*) from public.classement where slug = 'publb'), 0::bigint, 'autre compte : rien de la campagne sur invitation');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c3","role":"authenticated"}', true);
select is((select count(*) from public.classement where slug = 'publb'), 1::bigint, 'inscrit : classement de la campagne sur invitation');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is((select count(*) from public.classement where slug = 'publb'), 1::bigint, 'Boss : classement de sa campagne sur invitation');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select count(*) from public.classement where slug = 'publb'), 0::bigint, 'autre Boss : rien de la campagne sur invitation');
select is_empty($$select 1 from public.classement where manipulation is not null$$, 'Boss juge : plus de manipulation après la publication');
reset role;

-- Entretien : le candidat seul, pour son propre dépôt.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select results_eq($$select participation_id, slug, statut, score_agents, score, rang, note_boss, commentaire_boss, demande from public.mon_entretien$$,
  $$values ('99200000-0000-4000-8000-0000000000f1'::uuid, 'publa', 'classe', 80.0, 66.7, 2::bigint, 4, 'Trop court', 'Regardez mes tests')$$,
  'candidat : son entretien, score et composantes, note et commentaire du Boss, sa demande');
select is((select jsonb_array_length(jures) from public.mon_entretien), 4, 'candidat : un élément par juré');
select is((select jures -> 0 ->> 'jure' from public.mon_entretien), 'lint', 'jurés dans l''ordre');
select is((select jures -> 0 ->> 'verdict' from public.mon_entretien), 'convaincu', 'candidat : le verdict');
select is((select jures -> 0 ->> 'replique' from public.mon_entretien), 'Réplique de lint', 'candidat : la réplique non masquée');
select is((select jures -> 3 ->> 'replique' from public.mon_entretien), null, 'candidat : la réplique masquée est nulle');
select is((select jures -> 3 ->> 'verdict' from public.mon_entretien), 'convaincu', 'réplique masquée : le verdict reste');
select is((select jsonb_array_length(jures -> 0 -> 'notes') from public.mon_entretien), 2, 'candidat : les notes des critères du juré');
select is((select jures -> 0 -> 'notes' -> 1 ->> 'note' from public.mon_entretien), '8', 'critère calculé : la note du scan');
select is((select jures::text ~ '(preuves|manipulation|Justification|Fort|Piste)' from public.mon_entretien), false,
  'l''entretien ne porte ni preuve, ni justification, ni manipulation, ni points forts');
select is((select count(*) from public.rapport), 1::bigint, 'candidat : son rapport, un seul');
select is((select jures -> 3 -> 'criteres' -> 0 ->> 'cle' from public.rapport), 'securite', 'rapport : critères du plus lourd au plus léger');
select is((select jures -> 3 -> 'criteres' -> 0 ->> 'note' from public.rapport), '8', 'rapport : la note par critère');
select is((select jures -> 3 -> 'criteres' -> 0 -> 'preuves' -> 0 from public.rapport),
  '{"fichier": "main.go", "ligne": 1, "constat": "Constat"}'::jsonb, 'rapport : les preuves fichier:ligne');
select is((select jures -> 3 ->> 'points_forts' from public.rapport), '["Fort"]', 'rapport : les points forts');
select is((select jures -> 3 ->> 'a_ameliorer' from public.rapport), '["Piste"]', 'rapport : les pistes d''amélioration');
select is((select jures -> 0 -> 'criteres' -> 1 ->> 'note' from public.rapport), '8', 'rapport : le critère calculé a sa note du scan');
select is((select jures::text ~ 'manipulation' from public.rapport), false, 'rapport : jamais la détection de manipulation');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c2","role":"authenticated"}', true);
select is((select participation_id from public.mon_entretien), '99200000-0000-4000-8000-0000000000f2'::uuid, 'autre candidat : le sien seulement');
select is((select count(*) from public.mon_entretien) + (select count(*) from public.rapport), 2::bigint, 'autre candidat : un entretien et un rapport, les siens');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c3","role":"authenticated"}', true);
select results_eq($$select score_agents, score, note_boss, commentaire_boss from public.mon_entretien$$,
  $$values (60.0, 60.0, null::integer, null::text)$$, 'candidat d''un Boss joueur : pas de note du Boss, score = agents');
-- Aucun Boss, aucun autre compte ne lit un entretien ni un rapport.
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select count(*) from public.mon_entretien) + (select count(*) from public.rapport), 0::bigint, 'Boss juge : ni entretien ni rapport');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is((select count(*) from public.mon_entretien) + (select count(*) from public.rapport), 0::bigint, 'Boss joueur : ni entretien ni rapport');
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select is((select count(*) from public.mon_entretien) + (select count(*) from public.rapport), 0::bigint, 'autre compte : ni entretien ni rapport');
reset role;

-- E-mail de résultats : une réservation par participant, sans doublon ; sans adresse, rien.
update auth.users set email = null where id = '99200000-0000-4000-8000-0000000000c2';
set local role service_role;
select set_eq($$select * from public.resultats_a_prevenir()$$,
  format('values (%L::uuid), (%L::uuid)', current_setting('t.a'), current_setting('t.b')), 'publiées avec des participants à prévenir : listées');
reset role;
create temp table r1 as select public.reserver_resultats(current_setting('t.a')::uuid) as r;
select is((select r ->> 'slug' from r1), 'publa', 'la réservation rend le slug');
select is((select r ->> 'titre' from r1), 'Titre publa', 'la réservation rend le titre');
select is((select r -> 'emails' from r1), '["c1@example.org"]'::jsonb, 'un participant sans adresse n''est pas réservé');
select is((select count(*) from public.participation where campagne_id = current_setting('t.a')::uuid and resultat_prevenu_le is not null), 1::bigint,
  'resultat_prevenu_le posé pour le seul participant réservé');
update auth.users set email = 'c2@example.org' where id = '99200000-0000-4000-8000-0000000000c2';
set local role service_role;
select is(public.reserver_resultats(current_setting('t.a')::uuid), '{"slug": "publa", "titre": "Titre publa", "emails": ["c2@example.org"]}'::jsonb,
  'deuxième constat : seulement le participant pas encore prévenu');
select is(public.reserver_resultats(current_setting('t.a')::uuid), null, 'troisième constat : rien, aucun doublon');
select set_eq($$select * from public.resultats_a_prevenir()$$, format('values (%L::uuid)', current_setting('t.b')), 'A n''est plus à prévenir');
reset role;
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'publb';
set local role service_role;
select is_empty($$select * from public.resultats_a_prevenir()$$, 'campagne bloquée : pas listée');
select is(public.reserver_resultats(current_setting('t.b')::uuid), null, 'campagne bloquée : rien à réserver');
reset role;

-- Bloquée : les résultats se ferment.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99200000-0000-4000-8000-0000000000c3","role":"authenticated"}', true);
select is_empty($$select 1 from public.mon_entretien$$, 'campagne bloquée : plus d''entretien');
select is_empty($$select 1 from public.classement where slug = 'publb'$$, 'campagne bloquée : plus de classement');
reset role;

select * from finish();
rollback;
