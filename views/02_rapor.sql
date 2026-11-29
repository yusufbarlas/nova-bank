-- Rapor katmanı: Yönetici Raporu bu view'lardan okur.
-- Temiz katmanın (v_) üstünde kurulur; her view bir analiz dosyasıyla aynı sonucu verir.
-- Dönemler ve eşikler analizlerle aynı (F'deki P1-P7, E16-E28).
-- Dosya tekrar çalıştırılabilir (create or replace).

begin;

-- ---------------------------------------------------------------------
-- G2 · ana banka karnesi (g2_ana_banka_skoru.sql)
-- ---------------------------------------------------------------------

-- bir satır: müşteri (açık ve 90 günü dolmuş, 1594); 5 işaret, skor, grup
create or replace view r_g2_karne as
with kapsam as (
    select musteri_id
    from v_musteriler
    where durum = 'acik'
      and kayit_tarihi <= date '2026-07-03'
),
hesap_islemleri as materialized (
    select h.musteri_id, i.analiz_tarihi, i.islem_turu_kodu, i.yon, i.tutar,
           i.kendi_hesabina, i.otomatik_talimat
    from kapsam k
    inner join v_hesaplar h on h.musteri_id = k.musteri_id
    inner join v_islemler i on i.hesap_id = h.hesap_id
    where i.analiz_tarihi between '2026-07-03' and '2026-09-30'
),
maaslar as (
    select musteri_id, analiz_tarihi as maas_tarihi, tutar
    from hesap_islemleri
    where islem_turu_kodu = 'MAAS' and yon = 'giris'
),
maas as (
    select musteri_id, count(*) as maas_sayisi, sum(tutar) as maas_toplam_tl
    from maaslar
    group by musteri_id
),
sizinti as (
    select ms.musteri_id, sum(t.tutar) as sizinti_tl
    from maaslar ms
    inner join hesap_islemleri t
        on t.musteri_id = ms.musteri_id
       and t.analiz_tarihi between ms.maas_tarihi and ms.maas_tarihi + 3
    where t.yon = 'cikis' and t.kendi_hesabina = true
    group by ms.musteri_id
),
talimat as (
    select musteri_id, count(*) as talimat_sayisi
    from hesap_islemleri
    where otomatik_talimat = true
    group by musteri_id
),
kart as (
    select kr.musteri_id, count(*) as kart_harcama_sayisi
    from kapsam k
    inner join v_kartlar kr on kr.musteri_id = k.musteri_id
    inner join v_kart_harcamalari kh on kh.kart_id = kr.kart_id
    where kh.harcama_zamani::date between '2026-07-03' and '2026-09-30'
    group by kr.musteri_id
),
uygulama as (
    select da.musteri_id, count(*) as giris_gunu
    from kapsam k
    inner join v_dijital_aktivite da on da.musteri_id = k.musteri_id
    where da.tarih between '2026-07-03' and '2026-09-30'
    group by da.musteri_id
),
isaretler as (
    select
        k.musteri_id,
        case when m.maas_sayisi >= 2 then 1 else 0 end as maas_isareti,
        case when m.maas_sayisi >= 2
              and coalesce(s.sizinti_tl, 0) / m.maas_toplam_tl < 0.50
             then 1 else 0 end as sizinti_isareti,
        case when t.talimat_sayisi >= 1 then 1 else 0 end as talimat_isareti,
        case when ka.kart_harcama_sayisi >= 15 then 1 else 0 end as kart_isareti,
        case when u.giris_gunu >= 24 then 1 else 0 end as uygulama_isareti
    from kapsam k
    left join maas m      on m.musteri_id = k.musteri_id
    left join sizinti s   on s.musteri_id = k.musteri_id
    left join talimat t   on t.musteri_id = k.musteri_id
    left join kart ka     on ka.musteri_id = k.musteri_id
    left join uygulama u  on u.musteri_id = k.musteri_id
)
select
    *,
    maas_isareti + sizinti_isareti + talimat_isareti + kart_isareti + uygulama_isareti as skor,
    case
        when maas_isareti + sizinti_isareti + talimat_isareti + kart_isareti + uygulama_isareti >= 4 then 'ana'
        when maas_isareti + sizinti_isareti + talimat_isareti + kart_isareti + uygulama_isareti >= 2 then 'ikincil'
        else 'pasif'
    end as grup
from isaretler;

-- bir satır: ana banka grubu; 90 günü dolmamış açık müşteriler ayrı satırda (E17)
create or replace view r_g2_gruplar as
select
    grup as ana_banka_grubu,
    count(*) as musteri_sayisi,
    round(count(*) * 100.0 / sum(count(*)) over (), 2) as pay_yuzde
from r_g2_karne
group by grup
union all
select
    '90 gunu dolmamis' as ana_banka_grubu,
    count(*) as musteri_sayisi,
    null as pay_yuzde
from v_musteriler
where durum = 'acik'
  and kayit_tarihi > date '2026-07-03';

-- ---------------------------------------------------------------------
-- G1 · maaş sızıntısı (g1_maas_sizintisi.sql)
-- ---------------------------------------------------------------------

-- bir satır: müşteri x ay (maaşın yattığı ay), 2025-01'den; oran, grup, FTP kaybı
create or replace view r_g1_maas_ay as
with maas_girisleri as materialized (
    select vh.musteri_id, vi.analiz_tarihi as maas_tarihi, vi.tutar as maas_tl
    from v_islemler vi
    inner join v_hesaplar vh on vi.hesap_id = vh.hesap_id
    where vi.islem_turu_kodu = 'MAAS'
      and vi.yon = 'giris'
      and vi.analiz_tarihi >= '2025-01-01'
),
kendi_cikislar as materialized (
    select vh.musteri_id, vi.analiz_tarihi as cikis_tarihi, vi.tutar as cikis_tl
    from v_islemler vi
    inner join v_hesaplar vh on vi.hesap_id = vh.hesap_id
    where vi.kendi_hesabina = true
      and vi.yon = 'cikis'
),
maas_sizinti as (
    select mg.musteri_id, mg.maas_tarihi, mg.maas_tl, coalesce(sum(kc.cikis_tl), 0) as giden_tl
    from maas_girisleri mg
    left join kendi_cikislar kc
        on kc.musteri_id = mg.musteri_id
       and kc.cikis_tarihi between mg.maas_tarihi and mg.maas_tarihi + 3
    group by mg.musteri_id, mg.maas_tarihi, mg.maas_tl
)
select
    ms.musteri_id,
    vrf.ay,
    ms.maas_tarihi,
    ms.maas_tl,
    ms.giden_tl,
    ms.giden_tl / ms.maas_tl * 100 as sizinti_orani,
    case
        when ms.giden_tl = 0 then 'yok'
        when ms.giden_tl / ms.maas_tl * 100 < 50 then '%1-49'
        else '%50+'
    end as sizinti_grubu,
    ms.giden_tl * vrf.yillik_oran / 100 / 12 as ftp_kaybi_tl
from maas_sizinti ms
inner join v_referans_faizler vrf
    on date_trunc('month', ms.maas_tarihi)::date = vrf.ay;

-- bir satır: ay (2025-01 - 2026-09); kişi oranı ve tutar oranı
create or replace view r_g1_trend as
select
    ay,
    count(*) as maasli_musteri,
    count(*) filter (where sizinti_grubu = '%50+') as sizdiran_musteri,
    round(count(*) filter (where sizinti_grubu = '%50+') * 100.0 / count(*), 2) as kisi_orani,
    round(sum(maas_tl), 2) as maas_toplam_tl,
    round(sum(giden_tl), 2) as giden_toplam_tl,
    round(sum(giden_tl) * 100.0 / sum(maas_tl), 2) as tutar_orani,
    round(sum(ftp_kaybi_tl), 2) as ftp_kaybi_tl
from r_g1_maas_ay
group by ay;

-- bir satır: sızıntı grubu x ana banka grubu (son 90 gün, en az 2 maaş)
create or replace view r_g1_fotograf as
with donem_ozet as (
    select
        ma.musteri_id,
        k.grup as ana_banka_grubu,
        sum(ma.maas_tl) as maas_toplam_tl,
        sum(ma.giden_tl) as giden_toplam_tl,
        case
            when sum(ma.giden_tl) = 0 then 'yok'
            when sum(ma.giden_tl) * 100.0 / sum(ma.maas_tl) < 50 then '%1-49'
            else '%50+'
        end as sizinti_grubu,
        sum(ma.ftp_kaybi_tl) as ftp_kaybi_tl
    from r_g1_maas_ay ma
    inner join r_g2_karne k on k.musteri_id = ma.musteri_id
    where ma.maas_tarihi between '2026-07-03' and '2026-09-30'
    group by ma.musteri_id, k.grup
    having count(*) >= 2
)
select
    sizinti_grubu,
    ana_banka_grubu,
    count(*) as musteri_sayisi,
    round(count(*) * 100.0 / sum(count(*)) over (), 2) as musteri_payi,
    round(sum(maas_toplam_tl), 2) as maas_toplam_tl,
    round(sum(giden_toplam_tl), 2) as giden_toplam_tl,
    round(sum(giden_toplam_tl) * 100.0 / sum(maas_toplam_tl), 2) as tutar_orani,
    round(sum(ftp_kaybi_tl), 2) as ftp_kaybi_tl,
    round(sum(ftp_kaybi_tl) * 100.0 / sum(sum(ftp_kaybi_tl)) over (), 2) as ftp_payi
from donem_ozet
group by sizinti_grubu, ana_banka_grubu;

-- ---------------------------------------------------------------------
-- G3 · rakibe giden para (g3_rakibe_giden_para.sql)
-- ---------------------------------------------------------------------

-- bir satır: müşteri x ürün türü x rakip banka (açık müşteriler, 2026-04 - 2026-09)
create or replace view r_g3_rakip_urunler as
with rakip_odemeler as materialized (
    select vh.musteri_id,
           vi.islem_turu_kodu as urun_turu,
           vi.karsi_banka_kodu as banka_kodu,
           vi.analiz_tarihi as odeme_tarihi,
           vi.tutar as odeme_tl
    from v_musteriler m
    inner join v_hesaplar vh on vh.musteri_id = m.musteri_id
    inner join v_islemler vi on vi.hesap_id = vh.hesap_id
    where m.durum = 'acik'
      and vi.islem_turu_kodu in ('KART_BORCU_DIS', 'KREDI_TAKSIT_DIS')
      and vi.yon = 'cikis'
      and vi.analiz_tarihi between '2026-04-01' and '2026-09-30'
),
aylik_odemeler as (
    select musteri_id, urun_turu, banka_kodu,
           date_trunc('month', odeme_tarihi)::date as ay,
           sum(odeme_tl) as odeme_tl,
           count(*) as odeme_sayisi
    from rakip_odemeler
    group by musteri_id, urun_turu, banka_kodu, date_trunc('month', odeme_tarihi)
)
select
    a.musteri_id,
    a.urun_turu,
    a.banka_kodu,
    vb.banka_adi,
    sum(a.odeme_sayisi) as odeme_sayisi,
    count(*) as odeme_ay_sayisi,
    round(sum(a.odeme_tl), 2) as toplam_odeme_tl,
    round(sum(a.odeme_tl) / count(*), 2) as ortalama_aylik_tl,
    max(a.ay) as son_odeme_ayi,
    case when max(a.ay) >= '2026-08-01' then 'devam ediyor' else 'durmus' end as durum,
    case when sum(a.odeme_sayisi) >= 3 then 'duzenli' else 'duzensiz' end as odeme_duzeni
from aylik_odemeler a
inner join v_bankalar vb on vb.banka_kodu = a.banka_kodu
group by a.musteri_id, a.urun_turu, a.banka_kodu, vb.banka_adi;

-- bir satır: rakip banka x ürün türü (düzenli ve devam eden ürünler)
create or replace view r_g3_bankalar as
select
    banka_kodu,
    banka_adi,
    urun_turu,
    count(*) as urun_sayisi,
    count(distinct musteri_id) as musteri_sayisi,
    round(sum(ortalama_aylik_tl), 2) as aylik_tl,
    round(sum(ortalama_aylik_tl) * 100.0 / sum(sum(ortalama_aylik_tl)) over (), 2) as tl_payi
from r_g3_rakip_urunler
where odeme_duzeni = 'duzenli'
  and durum = 'devam ediyor'
group by banka_kodu, banka_adi, urun_turu;

-- bir satır: ana banka grubu (açık müşteriler; 90 günü dolmamışlar "g2 disi")
create or replace view r_g3_gruplar as
with rakip_musteri as (
    select musteri_id,
           bool_or(urun_turu = 'KART_BORCU_DIS') as rakip_kart,
           bool_or(urun_turu = 'KREDI_TAKSIT_DIS') as rakip_kredi,
           sum(ortalama_aylik_tl) as aylik_tl
    from r_g3_rakip_urunler
    where odeme_duzeni = 'duzenli'
      and durum = 'devam ediyor'
    group by musteri_id
)
select
    coalesce(ka.grup, 'g2 disi') as ana_banka_grubu,
    count(*) as musteri_sayisi,
    count(rm.musteri_id) as rakip_urunlu,
    round(count(rm.musteri_id) * 100.0 / count(*), 2) as rakip_orani,
    count(*) filter (where rm.rakip_kart) as rakip_kartli,
    count(*) filter (where rm.rakip_kredi) as rakip_kredili,
    round(sum(rm.aylik_tl), 2) as aylik_tl
from v_musteriler m
left join r_g2_karne ka on ka.musteri_id = m.musteri_id
left join rakip_musteri rm on rm.musteri_id = m.musteri_id
where m.durum = 'acik'
group by coalesce(ka.grup, 'g2 disi');

-- ---------------------------------------------------------------------
-- G4 · harcama haritası (g4_harcama_haritasi.sql)
-- ---------------------------------------------------------------------

-- bir satır: ay x yaş grubu x kategori; pay = o ay o yaş grubunun kart harcaması içindeki yüzde
create or replace view r_g4_kategori_pay as
with harcama as (
    select
        kh.tutar,
        kh.kategori_kodu,
        date_trunc('month', kh.harcama_zamani)::date as ay,
        case
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 18 and 25 then '18-25'
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 26 and 35 then '26-35'
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 36 and 50 then '36-50'
            else '51+'
        end as yas_grubu
    from v_kart_harcamalari kh
    inner join v_kartlar k on k.kart_id = kh.kart_id
    inner join v_musteriler m on m.musteri_id = k.musteri_id
),
ozet as (
    select ay, yas_grubu, kategori_kodu, sum(tutar) as toplam_tutar
    from harcama
    group by ay, yas_grubu, kategori_kodu
)
select
    ay,
    yas_grubu,
    kategori_kodu,
    toplam_tutar,
    round(toplam_tutar * 100.0 / nullif(sum(toplam_tutar) over (partition by ay, yas_grubu), 0), 2) as pay_yuzde
from ozet;

-- ---------------------------------------------------------------------
-- G5 · kampanya etkisi (g5_kampanya_etkisi.sql)
-- ---------------------------------------------------------------------

-- bir satır: kampanya; karar kategori sütunlarına dayanır (E28), başabaş oranı eklendi
create or replace view r_g5_kampanyalar as
with donemler as (
    select kampanya_id, kategori_kodu, 'oncesi' as donem,
           baslangic - 30 as donem_baslangic, baslangic - 1 as donem_bitis, 30 as gun_sayisi
    from v_kampanyalar
    union all
    select kampanya_id, kategori_kodu, 'kampanya' as donem,
           baslangic as donem_baslangic, bitis as donem_bitis, bitis - baslangic + 1 as gun_sayisi
    from v_kampanyalar
    union all
    select kampanya_id, kategori_kodu, 'sonrasi' as donem,
           bitis + 1 as donem_baslangic, bitis + 30 as donem_bitis, 30 as gun_sayisi
    from v_kampanyalar
),
uygun_musteriler as (
    select kh.kampanya_id, kh.musteri_id, kh.grup
    from donemler d
    inner join v_kampanya_hedefleri kh on kh.kampanya_id = d.kampanya_id
    where d.donem = 'oncesi'
      and exists (
          select 1
          from v_kartlar k
          where k.musteri_id = kh.musteri_id
            and k.aktivasyon_tarihi <= d.donem_baslangic
            and (k.kapanis_tarihi is null or k.kapanis_tarihi > d.donem_baslangic)
      )
),
musteri_donem as materialized (
    select
        um.kampanya_id, um.musteri_id, um.grup, d.donem, d.gun_sayisi,
        sum(case when h.kategori_kodu = d.kategori_kodu then h.tutar else 0 end) as kategori_harcama,
        coalesce(sum(h.tutar), 0) as toplam_harcama,
        sum(case when h.kategori_kodu = d.kategori_kodu then h.uye_isyeri_komisyonu else 0 end) as kategori_komisyon,
        coalesce(sum(case when h.kampanya_id = um.kampanya_id and h.kampanya_donemi_icinde
                          then h.indirim_tutari else 0 end), 0) as indirim,
        coalesce(sum(case when h.kampanya_id = um.kampanya_id and h.kampanya_donemi_icinde
                          then h.tutar else 0 end), 0) as indirimli_harcama
    from uygun_musteriler um
    inner join donemler d on d.kampanya_id = um.kampanya_id
    left join v_kartlar k on k.musteri_id = um.musteri_id
    left join v_kart_harcamalari h
        on h.kart_id = k.kart_id
       and (h.harcama_zamani at time zone 'Europe/Istanbul')::date between d.donem_baslangic and d.donem_bitis
    group by um.kampanya_id, um.musteri_id, um.grup, d.donem, d.gun_sayisi
),
grup_donem as (
    select
        kampanya_id, grup, donem, gun_sayisi,
        count(*) as kisi_sayisi,
        sum(kategori_harcama) / count(*) / gun_sayisi as gunluk_kategori,
        sum(toplam_harcama) / count(*) / gun_sayisi as gunluk_toplam,
        sum(kategori_komisyon) / count(*) / gun_sayisi as gunluk_kat_komisyon,
        sum(indirim) as toplam_indirim,
        sum(indirimli_harcama) as toplam_indirimli_harcama
    from musteri_donem
    group by kampanya_id, grup, donem, gun_sayisi
),
kampanya_ozet as (
    select
        kampanya_id,
        max(case when donem = 'kampanya' then gun_sayisi end)                               as kampanya_gun,
        max(case when grup = 'hedef'   and donem = 'kampanya' then kisi_sayisi end)         as hedef_kisi,
        max(case when grup = 'kontrol' and donem = 'kampanya' then kisi_sayisi end)         as kontrol_kisi,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_kategori end)     as h_once_kat,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_kategori end)     as h_kamp_kat,
        max(case when grup = 'hedef'   and donem = 'sonrasi'  then gunluk_kategori end)     as h_sonra_kat,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_kategori end)     as k_once_kat,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_kategori end)     as k_kamp_kat,
        max(case when grup = 'kontrol' and donem = 'sonrasi'  then gunluk_kategori end)     as k_sonra_kat,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_toplam end)       as h_once_top,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_toplam end)       as h_kamp_top,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_toplam end)       as k_once_top,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_toplam end)       as k_kamp_top,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_kat_komisyon end) as h_once_katkom,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_kat_komisyon end) as h_kamp_katkom,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_kat_komisyon end) as k_once_katkom,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_kat_komisyon end) as k_kamp_katkom,
        max(case when grup = 'hedef'   and donem = 'kampanya' then toplam_indirim end)      as indirim,
        max(case when grup = 'hedef'   and donem = 'kampanya' then toplam_indirimli_harcama end) as indirimli_harcama
    from grup_donem
    group by kampanya_id
)
select
    o.kampanya_id,
    vk.kampanya_adi,
    vk.kategori_kodu,
    vk.indirim_orani,
    o.kampanya_gun,
    o.hedef_kisi,
    o.kontrol_kisi,
    round((o.h_kamp_kat - o.h_once_kat) - (o.k_kamp_kat - o.k_once_kat), 2) as net_etki_kategori,
    round((o.h_sonra_kat - o.h_once_kat) - (o.k_sonra_kat - o.k_once_kat), 2) as one_cekme_kategori,
    round((o.h_kamp_top - o.h_once_top) - (o.k_kamp_top - o.k_once_top), 2) as net_etki_toplam,
    round(((o.h_kamp_kat - o.h_once_kat) - (o.k_kamp_kat - o.k_once_kat)) * o.kampanya_gun * o.hedef_kisi, 2) as ek_harcama,
    round(((o.h_kamp_katkom - o.h_once_katkom) - (o.k_kamp_katkom - o.k_once_katkom)) * o.kampanya_gun * o.hedef_kisi, 2) as ek_komisyon,
    o.indirim,
    round(((o.h_kamp_katkom - o.h_once_katkom) - (o.k_kamp_katkom - o.k_once_katkom)) * o.kampanya_gun * o.hedef_kisi
        - o.indirim, 2) as net_kazanc,
    round(((o.h_kamp_katkom - o.h_once_katkom) - (o.k_kamp_katkom - o.k_once_katkom)) * o.kampanya_gun * o.hedef_kisi * 100.0
        / o.indirimli_harcama, 2) as basabas_yuzde
from kampanya_ozet o
inner join v_kampanyalar vk on vk.kampanya_id = o.kampanya_id;

-- ---------------------------------------------------------------------
-- Özet · raporun üst kartları
-- ---------------------------------------------------------------------

-- bir satır: rapor tarihi (2026-09-30) itibarıyla ana sayılar
create or replace view r_ozet as
with aktif as (
    -- aktif müşteri (F, P3): son 90 günde kendi başlattığı işlem ya da kart harcaması olan açık müşteri
    select vh.musteri_id
    from v_musteriler m
    inner join v_hesaplar vh on vh.musteri_id = m.musteri_id
    inner join v_islemler vi on vi.hesap_id = vh.hesap_id
    where m.durum = 'acik'
      and vi.analiz_tarihi between '2026-07-03' and '2026-09-30'
      and vi.islem_turu_kodu not in ('MAAS', 'FAIZ')
      and not (vi.yon = 'giris'
               and vi.islem_turu_kodu in ('HAVALE', 'EFT', 'FAST')
               and coalesce(vi.kendi_hesabina, false) = false)
    union
    select kr.musteri_id
    from v_musteriler m
    inner join v_kartlar kr on kr.musteri_id = m.musteri_id
    inner join v_kart_harcamalari kh on kh.kart_id = kr.kart_id
    where m.durum = 'acik'
      and kh.harcama_zamani::date between '2026-07-03' and '2026-09-30'
),
rakip as (
    select count(distinct musteri_id) as rakip_urunlu_musteri,
           sum(ortalama_aylik_tl) as rakip_aylik_tl
    from r_g3_rakip_urunler
    where odeme_duzeni = 'duzenli'
      and durum = 'devam ediyor'
)
select
    (select count(*) from v_musteriler where durum = 'acik') as acik_musteri,
    (select count(*) from aktif) as aktif_musteri,
    (select count(*) from r_g2_karne) as g2_musteri,
    (select count(*) from r_g2_karne where grup = 'ana') as ana_banka_musteri,
    (select round(count(*) filter (where grup = 'ana') * 100.0 / count(*), 2) from r_g2_karne) as ana_banka_payi,
    (select sum(musteri_sayisi) from r_g1_fotograf) as maas_musterisi,
    (select sum(musteri_sayisi) from r_g1_fotograf where sizinti_grubu = '%50+') as sizdiran_musteri,
    (select round(sum(ftp_kaybi_tl), 2) from r_g1_fotograf) as ftp_kaybi_90_gun_tl,
    r.rakip_urunlu_musteri,
    round(r.rakip_aylik_tl, 2) as rakip_aylik_tl,
    (select round(sum(indirim), 2) from r_g5_kampanyalar) as kampanya_indirim_tl,
    (select round(sum(net_kazanc), 2) from r_g5_kampanyalar) as kampanya_net_kazanc_tl
from rakip r;

commit;

-- Kontrol (rapor view'ları analiz dosyalarıyla aynı sonucu vermeli):
-- r_g2_karne 1594 satır (ana 384, ikincil 593, pasif 617); r_g2_gruplar 4 satır, 90 günü dolmamış 294.
-- r_g1_maas_ay 6708 satır, %50+ 1713; r_g1_trend 21 ay; r_g1_fotograf toplam 621 kişi, %50+ 161, FTP 1,11 milyon TL.
-- r_g3_rakip_urunler 575 ürün, 537 müşteri; r_g3_bankalar 6 satır (Kuzey kart %44,26); r_g3_gruplar 4 satır
-- (rakip oranı ana 25,26 · ikincil 30,52 · pasif 23,50 · g2 dışı 0,34).
-- r_g4_kategori_pay 840 satır. r_g5_kampanyalar 6 satır, net kazanç toplamı -39.317,75 TL.
-- r_ozet: açık 1888, aktif 1693, rakip ürünlü 424 kişi, ayda 4.627.021 TL.
-- Süre: G2 zincirini taşıyan view'lar ~7 sn, r_ozet ~45 sn.
