-- Relecture des répliques (story 5.3, SPECS § 6, AD-9) : droits de regler_replique, répliques lisibles en prete par le Boss joueur
-- et par le Boss juge verrouillé, masquage et démasquage (seul audit.replique_masquee change), refus, par rôle (Boss juge, Boss
-- joueur, candidat, autre compte, visiteur, rôle de service).
-- Boss J (campagne J, juge), Boss K (campagne K, joueur), candidats C1, C2, autre compte A. J : d1 de C1 (quatre audits terminés),
-- d3 de C2 (pitch en échec) ; K : d2 de C1 (quatre audits terminés).
begin;
create extension if not exists pgtap with schema extensions;
select plan(38);

insert into auth.users (id, email)
select ('98100000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org'
from unnest(array['b1', 'b2', 'c1', 'c2', 'aa', 'ee', 'ad']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('98100000-0000-4000-8000-0000000000' || h)::uuid, '98' || h, 'repl_' || h, now(), '2026-11-25', now(),
  case h when 'ee' then 'en_attente' else 'actif' end
from unnest(array['b1', 'b2', 'c1', 'c2', 'aa', 'ee', 'ad']) h;
update public.compte set role = 'admin' where id = '98100000-0000-4000-8000-0000000000ad';
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select s, ('98100000-0000-4000-8000-0000000000' || b)::uuid, 'Titre ' || s, 'Thème', 'Brief', array['Go'], 'publique', r, 10,
  now() - interval '2 days', now() - interval '1 day', now() + interval '5 days'
from (values ('replj', 'b1', 'juge'), ('replk', 'b2', 'joueur')) v(s, b, r);
update public.campagne set statut = 'ouverte' where slug like 'repl%';
select set_config('t.' || substr(slug, 5), id::text, true) from public.campagne where slug like 'repl%';

insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('98100000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.' || c)::uuid,
  ('98100000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values (1, 'j', 'c1'), (2, 'k', 'c1'), (3, 'j', 'c2')) v(n, c, h);
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage,
  presentation, droit_declare_le)
select ('98100000-0000-4000-8000-0000000000d' || n)::uuid, ('98100000-0000-4000-8000-0000000000f' || n)::uuid,
  'aaaaaaaa-0000-4000-8000-00000000000' || n || '/bbbbbbbb-0000-4000-8000-000000000000/cccccccc-0000-4000-8000-000000000000.zip',
  repeat('a', 64), 1, 100, 6, 'Présentation', now()
from unnest(array[1, 2, 3]) n;
insert into public.audit (depot_id, jure, statut, resultat)
select ('98100000-0000-4000-8000-0000000000d' || n)::uuid, j.jure,
  case when n = 3 and j.jure = 'pitch' then 'echec' else 'termine' end,
  case when not (n = 3 and j.jure = 'pitch') then jsonb_build_object(
    'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'Justification',
      'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "Preuve"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
    'points_forts', '["Point fort"]'::jsonb, 'a_ameliorer', '["Piste"]'::jsonb,
    'manipulation_detectee', '{"detectee": false, "preuves": []}'::jsonb,
    'verdict', 'convaincu', 'replique', 'Réplique de ' || j.jure) end
from unnest(array[1, 2, 3]) n, (select distinct jure from public.critere) j;
select set_config('t.a1', id::text, true) from public.audit where depot_id = '98100000-0000-4000-8000-0000000000d1' and jure = 'sudo';
select set_config('t.a2', id::text, true) from public.audit where depot_id = '98100000-0000-4000-8000-0000000000d2' and jure = 'sudo';
select set_config('t.ae', id::text, true) from public.audit where depot_id = '98100000-0000-4000-8000-0000000000d3' and jure = 'pitch';
create temp table avant as select id, depot_id, jure, statut, resultat, usage, cout_usd from public.audit;

-- Droits : authenticated seul, PUBLIC, anon et le rôle de service non.
select is_empty($$
  select r from unnest(array['anon', 'service_role']) r
  where has_function_privilege(r, 'public.regler_replique(uuid, uuid, boolean)', 'execute')
$$, 'anon et le rôle de service n''exécutent pas regler_replique');
select ok(has_function_privilege('authenticated', 'public.regler_replique(uuid, uuid, boolean)', 'execute'), 'authenticated l''exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name = 'regler_replique'$$,
  'PUBLIC ne l''exécute pas');

-- Délibération : pas de relecture, aucune réplique lisible.
update public.campagne set statut = 'deliberation' where slug like 'repl%';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'P0001', 'Les répliques se relisent une fois la délibération terminée.', 'délibération : refusé');
select is_empty($$select * from public.depots_du_boss(current_setting('t.j')::uuid) where repliques is not null$$, 'délibération : aucune réplique (juge)');
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is_empty($$select * from public.depots_du_boss(current_setting('t.k')::uuid) where repliques is not null$$, 'délibération : aucune réplique (joueur)');
reset role;
update public.campagne set statut = 'prete' where slug like 'repl%';

-- Prete, Boss juge aux votes non verrouillés : refusé, rien de lisible.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'P0001', 'Verrouille tes votes avant de relire les répliques.', 'juge non verrouillé : refusé');
select is_empty($$select * from public.depots_du_boss(current_setting('t.j')::uuid) where repliques is not null$$, 'juge non verrouillé : aucune réplique');
reset role;
insert into public.vote_boss (participation_id, note, verrouille_le) values ('98100000-0000-4000-8000-0000000000f1', 5, now());

-- Boss juge verrouillé : lit les répliques (sans note, verdict, preuve ni code), les masque et les démasque.
set local role authenticated;
select is((select count(*)::integer from public.depots_du_boss(current_setting('t.j')::uuid) d, jsonb_array_elements(d.repliques) r,
    jsonb_object_keys(r) k where d.depot_id = '98100000-0000-4000-8000-0000000000d1'), 16, 'juge verrouillé : quatre répliques, quatre clés chacune');
select is((select count(*)::integer from public.depots_du_boss(current_setting('t.j')::uuid) d, jsonb_array_elements(d.repliques) r
    where d.depot_id = '98100000-0000-4000-8000-0000000000d3'), 3, 'juge verrouillé : un audit en échec n''a pas de réplique');
select is_empty($$select 1 from public.depots_du_boss(current_setting('t.j')::uuid) d
  where d.repliques::text ~ 'verdict|convaincu|note|Preuve|Justification|Point fort|Piste|manipulation'$$, 'juge verrouillé : ni note, verdict, preuve ni code');
select is((select (r ->> 'masquee')::boolean from public.depots_du_boss(current_setting('t.j')::uuid) d, jsonb_array_elements(d.repliques) r
  where r ->> 'audit' = current_setting('t.a1')), false, 'une réplique n''est pas masquée par défaut');
select is(public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true), true, 'juge verrouillé : masque');
select is((select (r ->> 'masquee')::boolean from public.depots_du_boss(current_setting('t.j')::uuid) d, jsonb_array_elements(d.repliques) r
  where r ->> 'audit' = current_setting('t.a1')), true, 'juge verrouillé : voit l''état masqué');
select is(public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true), true, 'masquer deux fois : sans effet');
select is(public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, false), false, 'juge verrouillé : démasque');
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, null)$$,
  'P0001', 'Réglage refusé : masquée ou non.', 'réglage absent refusé');
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.ae')::uuid, true)$$,
  'CT404', 'Réplique introuvable.', 'audit en échec : 404');
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a2')::uuid, true)$$,
  'CT404', 'Réplique introuvable.', 'audit d''une autre campagne : 404');
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, gen_random_uuid(), true)$$,
  'CT404', 'Réplique introuvable.', 'audit inconnu : 404');
select throws_ok($$update public.audit set replique_masquee = true$$, '42501', null, 'Boss juge : n''écrit pas audit directement');
reset role;
select is_empty($$select 1 from avant a join public.audit b using (id) where (a.depot_id, a.jure, a.statut, a.resultat, a.usage, a.cout_usd)
  is distinct from (b.depot_id, b.jure, b.statut, b.resultat, b.usage, b.cout_usd)$$, 'aucune note, aucun verdict ni audit ne change');

-- Boss joueur : lit les répliques de tous les dépôts, sans notes ; masque et démasque.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is((select jsonb_array_length(repliques) from public.depots_du_boss(current_setting('t.k')::uuid)), 4, 'Boss joueur : les quatre répliques');
select is_empty($$select 1 from public.depots_du_boss(current_setting('t.k')::uuid)
  where jury is not null or note_boss is not null or note_jury is not null or repliques::text ~ 'verdict|convaincu|note|Preuve|Justification|Point fort|Piste|manipulation'$$,
  'Boss joueur : ni jury, ni note, ni verdict, ni preuve');
select is(public.regler_replique(current_setting('t.k')::uuid, current_setting('t.a2')::uuid, true), true, 'Boss joueur : masque');
select is((select (r ->> 'masquee')::boolean from public.depots_du_boss(current_setting('t.k')::uuid) d, jsonb_array_elements(d.repliques) r
  where r ->> 'audit' = current_setting('t.a2')), true, 'Boss joueur : voit l''état masqué');
select throws_ok($$select public.regler_replique(current_setting('t.k')::uuid, current_setting('t.a1')::uuid, true)$$,
  'CT404', 'Réplique introuvable.', 'Boss joueur : audit d''une autre campagne, 404');
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'CT404', 'Campagne introuvable.', 'Boss d''une autre campagne : 404');
reset role;

-- Candidat, compte en attente, admin (pas Boss), visiteur, rôle de service : rien.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'CT404', 'Campagne introuvable.', 'candidat : 404');
select is_empty($$select * from public.depots_du_boss(current_setting('t.k')::uuid)$$, 'candidat : aucune réplique lisible');
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000ee","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'CT404', 'Campagne introuvable.', 'compte en attente : 404');
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  'CT404', 'Campagne introuvable.', 'admin (pas Boss) : 404');
reset role;
set local role anon;
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  '42501', null, 'visiteur : refusé');
reset role;
set local role service_role;
select throws_ok($$select public.regler_replique(current_setting('t.j')::uuid, current_setting('t.a1')::uuid, true)$$,
  '42501', null, 'rôle de service : refusé');
reset role;

-- Bloquée, compte suspendu, publiee : plus de réglage.
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'replk';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"98100000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select throws_ok($$select public.regler_replique(current_setting('t.k')::uuid, current_setting('t.a2')::uuid, false)$$,
  'P0001', 'Cette campagne est bloquée ou échue : les répliques ne changent plus.', 'bloquée : refusé');
reset role;
update public.campagne set bloquee_le = null, motif_blocage = null where slug = 'replk';
update public.compte set etat = 'suspendu' where id = '98100000-0000-4000-8000-0000000000b2';
set local role authenticated;
select throws_ok($$select public.regler_replique(current_setting('t.k')::uuid, current_setting('t.a2')::uuid, false)$$,
  'P0001', 'Ton compte n''est pas actif.', 'compte suspendu : refusé');
reset role;
update public.compte set etat = 'actif' where id = '98100000-0000-4000-8000-0000000000b2';
alter table public.campagne disable trigger campagne_transition;
update public.campagne set statut = 'publiee' where slug = 'replk';
set local role authenticated;
select throws_ok($$select public.regler_replique(current_setting('t.k')::uuid, current_setting('t.a2')::uuid, false)$$,
  'P0001', 'Les répliques se relisent une fois la délibération terminée.', 'publiee : refusé');
select is_empty($$select * from public.depots_du_boss(current_setting('t.k')::uuid)$$, 'publiee : aucune ligne');
reset role;
alter table public.campagne enable trigger campagne_transition;

select * from finish();
rollback;
