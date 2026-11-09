# G0 Veri Kalitesi Kararları

Veri: `seed/002_seed.sql` (2.000 müşteri, 2024-10-01 ile 2026-09-30 arası).
Kontrol sorguları: `quality/g0_veri_kalitesi.sql`.
Kontrol tarihi: 8 Kasım 2026. Düzeltme: 9 Kasım 2026, `schema/003_ters_kayit.sql`.

Genel kural: Analist ham veriyi değiştirmez. Bulunan her sorun veri sahibine bildirilir. Hesap defterindeki hatayı veri sahibi ters kayıtla (storno) düzeltir: hatalı kayıt silinmez, aynı tutarda ters yönde bir kayıtla iptal edilir, gerekirse doğru kayıt eklenir. Düzeltilemeyen bulgular analizde aşağıdaki kararlara göre ele alınır. Kontroller yalnız çözülmemiş sorunları gösterir.

## Bulgular ve kararlar

| # | Kontrol | Bulgu | Karar | Durum |
|---|---|---|---|---|
| G0.1 | Yönü, işlem türünün kuralıyla çelişen işlem | 4 maaş kaydı çıkış olarak yazılmış (işlem 83367, 125718, 128337, 178549) | Ters kayıt + doğru kayıt (giriş, valör asıl gün) | Düzeltildi; kontrol 0 |
| G0.2 | Kontrol grubunda olduğu kampanyadan indirim almış harcama | 2 harcama, Kampanya 1 (harcama 4216 müşteri 1379, harcama 4247 müşteri 740) | İki müşteri Kampanya 1'in etki ölçümünden çıkarılır. Kontrol grubu 20 kişiden 18'e iner; bu kampanyanın sonucuna küçük örneklem uyarısı yazılır. | Analiz kararı |
| G0.3 | Kampanyalı harcama, kampanyanın kategorisi ve tarihleri içinde mi | Kategori temiz. 15 harcama kampanya bittikten bir gün sonra indirim almış (Kampanya 1, 3, 5, 6) | Bu harcamalar kampanya dönemine sayılmaz. İndirim maliyetinde "kampanya dışında verilen indirim" olarak ayrı gösterilir. | Analiz kararı |
| G0.4 | Kredi kartı olmayan karta ait ekstre | Temiz | İşlem gerekmez. | Temiz |
| G0.5 | Müşteri kaydından önce açılmış hesap | Temiz | İşlem gerekmez. | Temiz |
| G0.6 | İşlem ve harcama, hesap ve kart açıkken mi yazılmış | Kart harcamaları temiz. 17 fatura hesabın açık olmadığı tarihte yazılmış: 6'sı hesap açılmadan 3 gün önce, 11'i hesap kapandıktan 5 gün sonra | Bu 17 fatura analizlerde hariç tutulur. Kapalı hesaba kayıt (ters kayıt dahil) yazılmaz. | Analiz kararı |
| G0.7 | Aynı işlemin birden fazla kez yazılması | 10 kopya grubu, toplam 20 kayıt (8 fatura, 2 FAST); hesap, tam zaman, tür, yön ve tutar aynı | Açık hesaplardaki 9 kopyaya (büyük işlem numarası) ters kayıt. Kapalı hesaptaki kopya (254560, hesap 618) analizde hariç tutulur. | 9 düzeltildi; kontrol 1 (kapalı hesap) |
| G0.8 | Eksik bilgi (defter bağlantısı, vadesiz TL hesabı, harcama ile defter tutarı) | Temiz | İşlem gerekmez. | Temiz |
| G0.9 | Tarihler veri dönemi içinde mi, tutarlar makul mü | Temiz. Düzeltme kayıtlarında valör tarihine bakılır. | İşlem gerekmez. | Temiz |
| G0.10 | Kurallara uymayan ters kayıt (aynı hesap, aynı tutar, ters yön, aynı tür; iptal edilen kayıt ters kayıt olamaz) | Temiz | İşlem gerekmez. | Temiz |

## Analizlerde uygulama

Analiz kararları temiz katman view'larında (`views/`) bir kez uygulanır; analizler ham tablolardan değil bu view'lardan okur. Ters kayıt ile iptal ettiği kayıt birlikte çıkarılır; analiz tarihi, valör tarihi varsa odur, yoksa işlem tarihidir.

## Temiz sonuçların sınanması

Temiz çıkan kontrollerin her biri için bir transaction içinde veriye bilerek bir hatalı kayıt konuldu. Her sorgu bu kaydı yakaladı, ardından her şey geri alındı. G0.10, bilerek bozuk ters kayıtlar içeren bir deneme verisiyle sınandı ve beş bozuk kaydın hepsini yakaladı. Yani 0 satır, sorgunun hatalı olmasından değil verinin temiz olmasından geliyor.
