-- =====================================================================
-- Nathy Exotic Fruits : configuration Supabase (à coller dans SQL Editor, puis Run)
-- Peut être relancé sans risque : les produits ne sont ajoutés que si la table est vide.
-- =====================================================================
create extension if not exists pg_net with schema extensions;

-- ---------- Tables ----------
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text not null check (category in ('fruits','jus','legumes','epicerie','niambane')),
  emoji text,
  tag text,
  image_url text,
  options jsonb not null default '[]',      -- [{"label":"1 kg","price":16500}] ; price null = sur demande
  in_stock boolean not null default true,
  visible boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.orders (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  ref text,
  customer_name text not null check (char_length(customer_name) <= 120),
  phone text not null check (char_length(phone) <= 40),
  zone text,
  address text not null check (char_length(address) <= 300),
  note text check (char_length(note) <= 500),
  payment text not null,
  items jsonb not null check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) between 1 and 80),
  subtotal int not null,
  delivery int,
  total int not null,
  status text not null default 'nouvelle'
);

-- Réglages secrets (jeton Telegram) : aucune règle d'accès = invisible depuis le site
create table if not exists public.private_settings (key text primary key, value text not null);

alter table public.products enable row level security;
alter table public.orders enable row level security;
alter table public.private_settings enable row level security;

-- ---------- Droits ----------
drop policy if exists "clients lisent les produits visibles" on public.products;
create policy "clients lisent les produits visibles" on public.products for select to anon using (visible = true);
drop policy if exists "admin gère les produits" on public.products;
create policy "admin gère les produits" on public.products for all to authenticated using (true) with check (true);

drop policy if exists "clients passent commande" on public.orders;
create policy "clients passent commande" on public.orders for insert to anon with check (true);
drop policy if exists "admin gère les commandes" on public.orders;
create policy "admin gère les commandes" on public.orders for all to authenticated using (true) with check (true);

-- ---------- Photos ----------
insert into storage.buckets (id, name, public) values ('produits','produits',true) on conflict (id) do nothing;
drop policy if exists "photos lisibles par tous" on storage.objects;
create policy "photos lisibles par tous" on storage.objects for select using (bucket_id = 'produits');
drop policy if exists "admin gère les photos" on storage.objects;
create policy "admin gère les photos" on storage.objects for all to authenticated
  using (bucket_id = 'produits') with check (bucket_id = 'produits');

-- ---------- Notification Telegram à chaque commande ----------
create or replace function public.notify_order() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare tok text; chat text; txt text; it jsonb; lines text := '';
begin
  select value into tok from private_settings where key = 'telegram_token';
  select value into chat from private_settings where key = 'telegram_chat_id';
  if tok is null or chat is null then return new; end if;
  for it in select * from jsonb_array_elements(new.items) loop
    lines := lines || format(E'• %s × %s (%s) : %s FCFA\n', it->>'qty', it->>'name', it->>'label',
      replace(to_char((it->>'price')::int * (it->>'qty')::int, 'FM999,999,999'), ',', ' '));
  end loop;
  txt := format(E'🛒 Nouvelle commande %s\n\n%s\nSous-total : %s FCFA\nLivraison (%s) : %s\nTOTAL : %s FCFA\nPaiement : %s\n\nNom : %s\nTél : %s\nAdresse : %s%s',
    coalesce(new.ref, new.id::text), lines,
    replace(to_char(new.subtotal, 'FM999,999,999'), ',', ' '),
    new.zone,
    case when new.delivery is null then 'à confirmer' else replace(to_char(new.delivery, 'FM999,999,999'), ',', ' ') || ' FCFA' end,
    replace(to_char(new.total, 'FM999,999,999'), ',', ' '),
    new.payment, new.customer_name, new.phone, new.address,
    case when new.note is not null then E'\nRemarque : ' || new.note else '' end);
  perform net.http_post(url := 'https://api.telegram.org/bot' || tok || '/sendMessage',
                        body := jsonb_build_object('chat_id', chat, 'text', txt));
  return new;
exception when others then
  return new;   -- une erreur Telegram ne doit jamais bloquer la commande
end $$;

drop trigger if exists on_order_insert on public.orders;
create trigger on_order_insert after insert on public.orders for each row execute function public.notify_order();

-- ---------- Produits de départ (prix finaux actuels) ----------
insert into public.products (name, category, emoji, tag, options, sort)
select * from (values
('Châtaigne','fruits','🌰',null,'[{"label": "le kg", "price": 15000}]'::jsonb,0),
('Cerise rouge','fruits','🍒',null,'[{"label": "le kg", "price": 29500}]'::jsonb,1),
('Litchi vrac XXL','fruits','🍑',null,'[{"label": "le kg", "price": 22500}]'::jsonb,2),
('Mangue avion','fruits','🥭',null,'[{"label": "le kg", "price": 19000}]'::jsonb,3),
('Figue noire','fruits','🫐',null,'[{"label": "le kg", "price": 26500}]'::jsonb,4),
('Kaki persimon','fruits','🍊',null,'[{"label": "le kg", "price": 14500}]'::jsonb,5),
('Ananas','fruits','🍍',null,'[{"label": "l''unité", "price": 5000}]'::jsonb,6),
('Ananas Victoria, île de la Réunion','fruits','🍍','Nouveauté','[{"label": "le kg", "price": 17090}]'::jsonb,7),
('Grenade de Turquie','fruits','🍎',null,'[{"label": "le kg", "price": 14500}]'::jsonb,8),
('Grenade d''Algérie','fruits','🍎',null,'[{"label": "le kg", "price": 12000}]'::jsonb,9),
('Raisin','fruits','🍇',null,'[{"label": "500 g", "price": 5500}]'::jsonb,10),
('Raisin vert','fruits','🍇',null,'[{"label": "500 g", "price": 5500}]'::jsonb,11),
('Raisin vert sans pépin d''Italie','fruits','🍇',null,'[{"label": "le kg", "price": 17000}]'::jsonb,12),
('Goyave de Martinique','fruits','🍐',null,'[{"label": "le kg", "price": 17500}]'::jsonb,13),
('Fruit de la passion (maracuja)','fruits','🟡',null,'[{"label": "le kg", "price": 19000}]'::jsonb,14),
('Fraise d''Égypte','fruits','🍓',null,'[{"label": "250 g", "price": 7700}]'::jsonb,15),
('Kiwi gold','fruits','🥝',null,'[{"label": "le kg", "price": 19000}]'::jsonb,16),
('Kiwi vert','fruits','🥝',null,'[{"label": "le kg", "price": 7500}]'::jsonb,17),
('Mangoustan','fruits','🟣',null,'[{"label": "le kg", "price": 24500}]'::jsonb,18),
('Pitaya jaune','fruits','🐉',null,'[{"label": "le kg", "price": 26500}]'::jsonb,19),
('Mûre','fruits','🫐',null,'[{"label": "125 g", "price": 7500}]'::jsonb,20),
('Myrtille','fruits','🫐',null,'[{"label": "125 g", "price": 7500}, {"label": "500 g", "price": 18500}]'::jsonb,21),
('Framboise','fruits','🍓',null,'[{"label": "125 g", "price": 7500}]'::jsonb,22),
('Groseille','fruits','🍒',null,'[{"label": "125 g", "price": 9000}]'::jsonb,23),
('Papaye','fruits','🍈',null,'[{"label": "le kg", "price": 4500}]'::jsonb,24),
('Pomme verte','fruits','🍏',null,'[{"label": "le kg", "price": 5000}]'::jsonb,25),
('Pomme rouge','fruits','🍎',null,'[{"label": "le kg", "price": 5000}]'::jsonb,26),
('Prune rouge','fruits','🍑',null,'[{"label": "le kg", "price": 7500}]'::jsonb,27),
('Orange du Maroc','fruits','🍊',null,'[{"label": "le kg", "price": 5000}]'::jsonb,28),
('Clémentine','fruits','🍊',null,'[{"label": "le kg", "price": 5000}]'::jsonb,29),
('Trio framboise, myrtille, groseille','fruits','🍓',null,'[{"label": "la barquette", "price": 12500}]'::jsonb,30),
('Trio framboise, mûre, myrtille','fruits','🫐',null,'[{"label": "la barquette", "price": 12500}]'::jsonb,31),
('Jus de bouye','jus','🥤',null,'[{"label": "50 cl", "price": 1500}, {"label": "1 L", "price": 2500}]'::jsonb,32),
('Jus de bissap','jus','🌺',null,'[{"label": "50 cl", "price": 1500}, {"label": "1 L", "price": 2500}]'::jsonb,33),
('Jus de ditakh','jus','🥤',null,'[{"label": "50 cl", "price": 1500}, {"label": "1 L", "price": 2500}]'::jsonb,34),
('Jus de madd','jus','🥤',null,'[{"label": "50 cl", "price": 1500}, {"label": "1 L", "price": 2500}]'::jsonb,35),
('Jus de mangue','jus','🥭',null,'[{"label": "50 cl", "price": 2000}, {"label": "1 L", "price": 3500}]'::jsonb,36),
('Jus d''orange','jus','🍊',null,'[{"label": "50 cl", "price": 2000}, {"label": "1 L", "price": 3500}]'::jsonb,37),
('Smoothie mangue-passion','jus','🥭',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 3500}]'::jsonb,38),
('Smoothie banane-mangue','jus','🍌',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 3500}]'::jsonb,39),
('Smoothie ananas-gingembre','jus','🍍',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 3500}]'::jsonb,40),
('Smoothie fraise-banane','jus','🍓',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 3500}]'::jsonb,41),
('Pulpe de passion avec pépins','jus','🟡',null,'[{"label": "le kg", "price": 7000}]'::jsonb,42),
('Pulpe de passion sans pépins','jus','🟡',null,'[{"label": "le kg", "price": 8500}]'::jsonb,43),
('Pulpe de ditakh','jus','🥣',null,'[{"label": "le kg", "price": 5500}]'::jsonb,44),
('Pulpe de mangue','jus','🥭',null,'[{"label": "le kg", "price": 5000}]'::jsonb,45),
('Pulpe de mangue-passion','jus','🥭',null,'[{"label": "le kg", "price": 7500}]'::jsonb,46),
('Mangue coupée en barquette','jus','🥭',null,'[{"label": "800 g", "price": 2500}]'::jsonb,47),
('Asperge','legumes','🌿',null,'[{"label": "500 g", "price": 11400}]'::jsonb,48),
('Brocoli vrac','legumes','🥦',null,'[{"label": "le kg", "price": 12000}]'::jsonb,49),
('Mini brocolini bimi','legumes','🥦',null,'[{"label": "200 g", "price": 10400}]'::jsonb,50),
('Endive','legumes','🥬',null,'[{"label": "blanche 500 g", "price": 9000}, {"label": "rouge 300 g", "price": 9000}]'::jsonb,51),
('Avocat hass','legumes','🥑',null,'[{"label": "le kg", "price": 16000}]'::jsonb,52),
('Haricots verts','legumes','🫛',null,'[{"label": "500 g", "price": 11500}]'::jsonb,53),
('Courgette ronde vrac','legumes','🥒',null,'[{"label": "le kg", "price": 15400}]'::jsonb,54),
('Fenouil vrac','legumes','🌱',null,'[{"label": "le kg", "price": 13400}]'::jsonb,55),
('Mini carotte orange','legumes','🥕',null,'[{"label": "200 g", "price": 10000}]'::jsonb,56),
('Champignons','legumes','🍄',null,'[{"label": "entier 250 g", "price": 6700}, {"label": "entier 500 g", "price": 8000}, {"label": "émincé 250 g", "price": 6700}]'::jsonb,57),
('Épinards','legumes','🥬',null,'[{"label": "125 g", "price": 5400}]'::jsonb,58),
('Salade iceberg','legumes','🥬',null,'[{"label": "la boule", "price": 7000}]'::jsonb,59),
('Roquette','legumes','🥬',null,'[{"label": "125 g", "price": 5400}]'::jsonb,60),
('Mâche','legumes','🥬',null,'[{"label": "150 g", "price": 5600}]'::jsonb,61),
('Mesclun','legumes','🥗',null,'[{"label": "125 g", "price": 5400}]'::jsonb,62),
('Laitue','legumes','🥬',null,'[{"label": "l''unité", "price": 6400}]'::jsonb,63),
('Tomate cerise','legumes','🍅',null,'[{"label": "duo 250 g", "price": 6400}, {"label": "rouge 250 g", "price": 6400}, {"label": "jaune 250 g", "price": 6400}]'::jsonb,64),
('Pomme de terre ratte du Touquet','legumes','🥔',null,'[{"label": "le kg", "price": 13400}]'::jsonb,65),
('Citron jaune','legumes','🍋',null,'[{"label": "le kg", "price": 11500}]'::jsonb,66),
('Sucrine verte','legumes','🥬',null,'[{"label": "l''unité", "price": 8000}]'::jsonb,67),
('Fleurs comestibles de pensée','legumes','🌸',null,'[{"label": "la barquette", "price": 10000}]'::jsonb,68),
('Confitures artisanales','epicerie','🍯',null,'[{"label": "pot", "price": null}]'::jsonb,69),
('Miel naturel','epicerie','🍯',null,'[{"label": "pot", "price": null}]'::jsonb,70),
('Huiles naturelles','epicerie','🫒',null,'[{"label": "bouteille", "price": null}]'::jsonb,71),
('Madd nature','niambane','🟤',null,'[{"label": "30 cl", "price": 2000}, {"label": "50 cl", "price": 5000}, {"label": "1 kg", "price": 10000}]'::jsonb,72),
('Toll','niambane','🟠',null,'[{"label": "30 cl", "price": 2000}, {"label": "50 cl", "price": 5000}, {"label": "1 kg", "price": 10000}]'::jsonb,73),
('Daakar','niambane','🟤',null,'[{"label": "30 cl", "price": 2000}, {"label": "50 cl", "price": 5000}, {"label": "1 kg", "price": 10000}]'::jsonb,74),
('Bouye','niambane','🥣',null,'[{"label": "30 cl", "price": 2000}, {"label": "50 cl", "price": 5000}, {"label": "1 kg", "price": 10000}]'::jsonb,75),
('Madd passion','niambane','🟡',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 6000}, {"label": "1 kg", "price": 12000}]'::jsonb,76),
('Madd mangue','niambane','🥭',null,'[{"label": "30 cl", "price": 2500}, {"label": "50 cl", "price": 6000}, {"label": "1 kg", "price": 12000}]'::jsonb,77)
) as v(name, category, emoji, tag, options, sort)
where not exists (select 1 from public.products);
