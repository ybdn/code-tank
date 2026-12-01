-- Bloquer et débloquer une campagne (story 7.4, FR37, AD-10) : droits de bloquer_campagne, debloquer_campagne, lister_campagnes et
-- lire_blocage par rôle (visiteur, service, membre, admin), effets (colonnes, ligne moderation, adresse du Boss rendue), refus (motif, déjà
-- bloquée, non bloquée, expirée, inconnue), campagne bloquée absente de la vue publique, motif lu par le Boss et les inscrits seuls, RPC du
-- Boss et du candidat refusées, déblocage sans autre effet, délibération bloquée (la clôture efface la clé sans poser prete, puis le Boss
-- relance) et campagne bloquée échue expirée par le cron.
-- A admin, X (d1) membre étranger, B1 Boss de c1 (ouverte, publique) où K (c1) est inscrit, B2 Boss de c2 (délibération, clé rangée), B3 de c3
-- (délibération échue), B4 de c4 (expirée), B5 de c5 (publiée) ; c6 sans Boss (compte supprimé).
begin;
create extension if not exists pgtap with schema extensions;
select plan(52);

insert into auth.users (id, email)
select ('31000000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['aa', 'b1', 'b2', 'b3', 'b4', 'b5', 'c1', 'd1']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, role, etat)
select ('31000000-0000-4000-8000-0000000000' || h)::uuid, '31' || h, 'blo_' || h, now(), '2026-11-25', now(), case h when 'aa' then 'admin' else 'membre' end, 'actif'
from unnest(array['aa', 'b1', 'b2', 'b3', 'b4', 'b5', 'c1', 'd1']) h;
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select 'blo' || n, case when n <= 5 then ('31000000-0000-4000-8000-0000000000b' || n)::uuid end, 'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10,
  now() - interval '10 days', case when n = 1 or n = 6 then now() + interval '3 days' else now() - interval '1 day' end,
  case when n in (1, 6) then now() + interval '5 days' when n = 3 then now() - interval '1 hour' else now() + interval '5 days' end
from generate_series(1, 6) n;
update public.campagne set statut = 'ouverte' where slug in ('blo1', 'blo2', 'blo3', 'blo4', 'blo5', 'blo6');
update public.campagne set statut = 'deliberation' where slug in ('blo3', 'blo5');
update public.campagne set statut = 'prete' where slug = 'blo5';
update public.campagne set statut = 'publiee', publiee_le = now() where slug = 'blo5';
update public.campagne set statut = 'expiree' where slug = 'blo4';
select set_config('t.c' || substr(slug, 4), id::text, true) from public.campagne where slug like 'blo%';
insert into public.participation (campagne_id, compte_id, etat, connaissance_envoi_le)
values (current_setting('t.c1')::uuid, '31000000-0000-4000-8000-0000000000c1', 'inscrit', now());
-- c2 : un dépôt, puis le lancement (clé factice) crée ses quatre audits a_envoyer.
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
values ('31000000-0000-4000-8000-0000000000f2', current_setting('t.c2')::uuid, null, now());
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
values ('31000000-0000-4000-8000-0000000000d2', '31000000-0000-4000-8000-0000000000f2',
  gen_random_uuid() || '/' || gen_random_uuid() || '/' || gen_random_uuid() || '.zip', repeat('a', 64), 1, 50000, 'Présentation', now());
set local role service_role;
select lives_ok($$select public.lancer_deliberation('31000000-0000-4000-8000-0000000000b2', current_setting('t.c2')::uuid, 'sk-ant-api03-FAUSSECLEBLOCAGE001', 2, 'v1')$$, 'c2 : lancement de la délibération');
reset role;

-- Droits.
select is(has_function_privilege('authenticated', 'public.bloquer_campagne(uuid, text)', 'execute')
  and has_function_privilege('authenticated', 'public.debloquer_campagne(uuid, text)', 'execute')
  and has_function_privilege('authenticated', 'public.lister_campagnes(text)', 'execute')
  and has_function_privilege('authenticated', 'public.lire_blocage(text)', 'execute'), true, 'authenticated exécute les quatre fonctions');
select is_empty($$
  select r, f from unnest(array['anon', 'service_role']) r, unnest(array['public.bloquer_campagne(uuid, text)', 'public.debloquer_campagne(uuid, text)',
    'public.lister_campagnes(text)', 'public.lire_blocage(text)']) f where has_function_privilege(r, f, 'execute')
$$, 'ni anon ni le rôle de service ne les exécutent');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
  and routine_name in ('bloquer_campagne', 'debloquer_campagne', 'lister_campagnes', 'lire_blocage')$$, 'PUBLIC ne les exécute pas');

-- Avant le blocage : c1 est dans la vue publique ; l'état de c1 hors blocage est gardé pour comparer au déblocage.
select is((select count(*) from public.campagne_phase where slug = 'blo1'), 1::bigint, 'c1 ouverte : visible dans la vue publique');
select set_config('t.avant', (select to_jsonb(c) - 'bloquee_le' - 'motif_blocage' from public.campagne c where slug = 'blo1')::text, true);

-- Refus : visiteur, service, membre.
set local role anon;
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le visiteur ne bloque rien');
select throws_ok($$select public.debloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le visiteur ne débloque rien');
reset role;
set local role service_role;
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le rôle de service ne bloque rien');
select throws_ok($$select public.debloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le rôle de service ne débloque rien');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'le Boss ne bloque pas sa propre campagne');
select throws_ok($$select public.debloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Réservé à l''administration.', 'le membre ne débloque rien');
select throws_ok($$select * from public.lister_campagnes()$$, 'P0001', 'Réservé à l''administration.', 'le membre ne liste pas les campagnes');
reset role;

-- Admin : refus de règle, puis blocage de c1.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, '  ')$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif vide : refus');
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, repeat('x', 501))$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif de 501 caractères : refus');
select throws_ok($$select public.bloquer_campagne(gen_random_uuid(), 'Motif')$$, 'P0001', 'Campagne introuvable.', 'campagne inconnue : refus');
select throws_ok($$select public.bloquer_campagne(current_setting('t.c4')::uuid, 'Motif')$$, 'P0001', 'Une campagne expirée ne se bloque pas.', 'campagne expirée : refus');
select throws_ok($$select public.debloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Cette campagne n''est pas bloquée.', 'débloquer une campagne non bloquée : refus');
select is((select r::text from public.bloquer_campagne(current_setting('t.c1')::uuid, '  Contenu contraire à la charte  ') r), '(b1@example.org,"Titre 1")', 'blocage de c1 : l''adresse du Boss et le titre sont rendus');
select throws_ok($$select public.bloquer_campagne(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Cette campagne est déjà bloquée.', 'bloquer deux fois : refus');
select is((select r::text from public.bloquer_campagne(current_setting('t.c6')::uuid, 'Compte supprimé') r), '(,"Titre 6")', 'c6 sans Boss : bloquée, aucune adresse');
select is((select email from public.bloquer_campagne(current_setting('t.c5')::uuid, 'Résultats contestés')), 'b5@example.org', 'c5 publiée : elle se bloque aussi');
select is((select slug || ':' || (bloquee_le is not null) from public.lister_campagnes('BLO1') l), 'blo1:true', 'lister_campagnes : recherche sans casse, c1 bloquée');
select is((select string_agg(slug, ',' order by slug) from (select slug from public.lister_campagnes() order by bloquee_le is not null desc limit 3) s), 'blo1,blo5,blo6', 'lister_campagnes : les bloquées d''abord');
reset role;
select is((select bloquee_le is not null and motif_blocage = 'Contenu contraire à la charte' from public.campagne where slug = 'blo1'), true, 'c1 : bloquee_le et motif_blocage (rogné) posés');
select is((select action || ':' || motif from public.moderation where campagne_id = current_setting('t.c1')::uuid), 'blocage:Contenu contraire à la charte', 'une ligne moderation de blocage');
select is((select count(*) from public.campagne_phase where slug in ('blo1', 'blo5')), 0::bigint, 'c1 et c5 bloquées : absentes de la vue publique');

-- Le motif se lit par le Boss et l'inscrit, pas par un autre compte.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select motif_blocage from public.lire_blocage('blo1')), 'Contenu contraire à la charte', 'le Boss lit le motif');
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select is((select motif_blocage from public.lire_blocage('blo1')), 'Contenu contraire à la charte', 'l''inscrit lit le motif');
select throws_ok($$select public.se_desinscrire(current_setting('t.c1')::uuid)$$, 'CT404', 'Campagne introuvable.', 'l''inscrit ne se désinscrit pas d''une campagne bloquée');
select throws_ok($$select public.peut_deposer(current_setting('t.c1')::uuid)$$, 'CT404', 'Campagne introuvable.', 'l''inscrit ne dépose pas dans une campagne bloquée');
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000d1","role":"authenticated"}', true);
select is_empty($$select * from public.lire_blocage('blo1')$$, 'un autre compte ne lit rien : le 404 reste');
select throws_ok($$select public.sinscrire(current_setting('t.c1')::uuid, true)$$, 'CT404', 'Campagne introuvable.', 'un autre compte ne s''inscrit pas');
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.supprimer_brouillon(current_setting('t.c1')::uuid)$$, 'P0001', 'Cette campagne est bloquée ou échue : elle ne se supprime plus.', 'le Boss ne supprime pas');
select throws_ok($$select public.ouvrir_campagne(current_setting('t.c1')::uuid)$$, 'P0001', 'Cette campagne est bloquée ou échue : elle ne s''ouvre plus.', 'le Boss n''ouvre pas');
select throws_ok($$select public.modifier_campagne(current_setting('t.c1')::uuid, 'T', 'T', 'B', array['Go'], 'publique', 'juge', 5,
  now() + interval '1 day', now() + interval '2 days', now() + interval '3 days')$$, 'P0001', 'Cette campagne est bloquée ou échue : elle ne se modifie plus.', 'le Boss ne modifie pas');
reset role;

-- Débloquer c1 : les deux colonnes reviennent à nul, rien d'autre ne change.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select is((select r::text from public.debloquer_campagne(current_setting('t.c1')::uuid, 'Erreur d''appréciation') r), '(b1@example.org,"Titre 1")', 'déblocage de c1 : l''adresse du Boss et le titre sont rendus');
reset role;
select is((select bloquee_le is null and motif_blocage is null from public.campagne where slug = 'blo1'), true, 'c1 : bloquee_le et motif_blocage à nul');
select is((select to_jsonb(c) - 'bloquee_le' - 'motif_blocage' from public.campagne c where slug = 'blo1')::text, current_setting('t.avant'), 'le reste de la ligne est inchangé');
select is((select action || ':' || motif from public.moderation where campagne_id = current_setting('t.c1')::uuid and action = 'deblocage'), 'deblocage:Erreur d''appréciation', 'une ligne moderation de déblocage');
select is((select count(*) from public.campagne_phase where slug = 'blo1'), 1::bigint, 'c1 débloquée : de nouveau dans la vue publique');

-- Délibération bloquée (c2) : plus de lancement, la clôture efface la clé sans poser prete, le déblocage laisse la relance au Boss.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select lives_ok($$select public.bloquer_campagne(current_setting('t.c2')::uuid, 'Contenu à vérifier')$$, 'c2 en délibération : blocage');
reset role;
set local role service_role;
select is(public.cloturer_deliberation(current_setting('t.c2')::uuid), 'deliberation', 'clôture de c2 bloquée : jamais prete');
reset role;
select is((select string_agg(distinct statut, ',') from public.audit where depot_id = '31000000-0000-4000-8000-0000000000d2'), 'echec', 'les audits a_envoyer sont passés en echec');
select is((select count(*) from vault.secrets where name = 'cle_boss_' || current_setting('t.c2')), 0::bigint, 'la clé est effacée de Vault');
select is((select statut from public.campagne where slug = 'blo2'), 'deliberation', 'c2 reste en délibération');
set local role service_role;
select throws_ok($$select public.lancer_deliberation('31000000-0000-4000-8000-0000000000b2', current_setting('t.c2')::uuid, 'sk-ant-api03-FAUSSECLEBLOCAGE002', 2, 'v1')$$,
  'P0001', 'Cette campagne est bloquée ou échue : la délibération ne part plus.', 'c2 bloquée : le Boss ne relance pas la délibération');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select lives_ok($$select public.debloquer_campagne(current_setting('t.c2')::uuid, 'Vérifiée')$$, 'c2 : déblocage');
reset role;
set local role service_role;
select lives_ok($$select public.lancer_deliberation('31000000-0000-4000-8000-0000000000b2', current_setting('t.c2')::uuid, 'sk-ant-api03-FAUSSECLEBLOCAGE002', 2, 'v1')$$, 'c2 débloquée : le Boss relance la délibération');
reset role;

-- Campagne bloquée échue (c3, délibération) : l'échéance court, le cron l'expire, le blocage reste posé.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select lives_ok($$select public.bloquer_campagne(current_setting('t.c3')::uuid, 'Échue pendant le blocage')$$, 'c3 échue : blocage');
reset role;
set local role service_role;
select is(public.passer_echues('expirer') - 'chemins', '{"n": 1, "echecs": 0}'::jsonb, 'le cron expire c3 comme les autres');
reset role;
select is((select statut || ':' || (bloquee_le is not null) from public.campagne where slug = 'blo3'), 'expiree:true', 'c3 expirée, blocage conservé');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"31000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select is((select email from public.debloquer_campagne(current_setting('t.c3')::uuid, 'Nettoyage')), 'b3@example.org', 'c3 expirée : le blocage se lève, elle reste expirée');
reset role;

select * from finish();
rollback;
