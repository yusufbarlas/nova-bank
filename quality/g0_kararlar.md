# G0 Veri Kalitesi Kararları

Veri: `seed/002_seed.sql` (2.000 müşteri, 2024-10-01 ile 2026-09-30 arası).
Kontrol sorguları: `quality/g0_veri_kalitesi.sql`.
Kontrol tarihi: 8 Kasım 2026.

Genel kural: Ham veri değiştirilmez. Bulunan her sorun veri sahibine bildirilir ve analizlerde aşağıdaki kararlara göre ele alınır.

## Bulgular ve kararlar

| # | Kontrol | Bulgu | Karar |
|---|---|---|---|
| G0.1 | Yönü, işlem türünün kuralıyla çelişen işlem | 4 maaş kaydı çıkış olarak yazılmış (işlem 83367, 125718, 128337, 178549) | Analizlerde giriş sayılır. Kayıtların maaş olduğu belli, sadece yönü yanlış; dışarıda bırakılırsa 4 müşterinin maaşı eksik görünür. |
| G0.2 | Kontrol grubunda olduğu kampanyadan indirim almış harcama | 2 harcama, Kampanya 1 (harcama 4216 müşteri 1379, harcama 4247 müşteri 740) | İki müşteri Kampanya 1'in etki ölçümünden çıkarılır. Kontrol grubu 20 kişiden 18'e iner; bu kampanyanın sonucuna küçük örneklem uyarısı yazılır. |
| G0.3 | Kampanyalı harcama, kampanyanın kategorisi ve tarihleri içinde mi | Kategori temiz. 15 harcama kampanya bittikten bir gün sonra indirim almış (Kampanya 1, 3, 5, 6) | Bu harcamalar kampanya dönemine sayılmaz. İndirim maliyetinde "kampanya dışında verilen indirim" olarak ayrı gösterilir. |
| G0.4 | Kredi kartı olmayan karta ait ekstre | Temiz | İşlem gerekmez. |
| G0.5 | Müşteri kaydından önce açılmış hesap | Temiz | İşlem gerekmez. |
| G0.6 | İşlem ve harcama, hesap ve kart açıkken mi yazılmış | Kart harcamaları temiz. 17 fatura hesabın açık olmadığı tarihte yazılmış: 6'sı hesap açılmadan 3 gün önce, 11'i hesap kapandıktan 5 gün sonra | Bu 17 fatura analizlerde hariç tutulur. Kapalı hesapta işlem olamaz; bırakılırsa müşteri aktif görünür. |
| G0.7 | Aynı işlemin birden fazla kez yazılması | 10 kopya grubu, toplam 20 kayıt (8 fatura, 2 FAST); hesap, tam zaman, tür, yön ve tutar aynı | Her gruptan tek kayıt (en küçük işlem numarası) sayılır, diğerleri analiz dışı bırakılır. |
| G0.8 | Eksik bilgi (defter bağlantısı, vadesiz TL hesabı, harcama ile defter tutarı) | Temiz | İşlem gerekmez. |
| G0.9 | Tarihler veri dönemi içinde mi, tutarlar makul mü | Temiz | İşlem gerekmez. |

## Temiz sonuçların sınanması

Temiz çıkan kontrollerin her biri için bir transaction içinde veriye bilerek bir hatalı kayıt konuldu. Her sorgu bu kaydı yakaladı, ardından her şey geri alındı. Yani 0 satır, sorgunun hatalı olmasından değil verinin temiz olmasından geliyor.
