# Warung Pintar 2.2: paket pasang

Isi folder ini siap diunggah apa adanya ke hosting statis (Netlify, Hostinger, Cloudflare Pages, GitHub Pages).

| Berkas | Fungsi |
|---|---|
| `index.html` | Seluruh aplikasi (beranda, masuk, kasir, stok, riwayat, pengaturan, kasbon, Premium, panel pemilik) |
| `manifest.webmanifest`, `icons/` | Pasang di layar HP (ikon, nama, warna) |
| `sw.js` | Tetap bisa dibuka tanpa internet |
| `_headers` | Header keamanan dasar (Netlify dan Cloudflare Pages) |
| `supabase-setup.sql` | Skema server. Sudah dijalankan di proyek Anda; hanya perlu jika membuat proyek baru |

## Langkah di dashboard Supabase (tidak bisa dilakukan dari luar)

1. **Authentication > URL Configuration**: isi *Site URL* dengan alamat situs Anda (mis. `https://warungpintar.id`) dan tambahkan alamat yang sama di *Redirect URLs*. Tanpa ini, tautan konfirmasi email dan reset kata sandi mengarah ke alamat yang salah.
2. **Authentication > SMTP**: pasang SMTP sendiri (mis. Resend, Brevo). Email bawaan Supabase sangat dibatasi jumlahnya, jadi pendaftar baru bisa tidak menerima email.
3. **Authentication > Attack Protection**: aktifkan perlindungan kata sandi bocor jika paket Anda mendukung.
4. Proyek paket gratis dijeda setelah lama tidak aktif. Buka dashboard sesekali, atau upgrade bila pengguna sudah banyak.

## Langganan Premium (Rp 30.000 per bulan)

Pelanggan bayar lewat transfer, lalu Anda mengonfirmasi. Akun pemilik selalu Premium gratis dan melihat menu **Pemilik**.

1. Jalankan bagian *Premium* di `supabase-setup.sql` (sudah dijalankan di proyek Anda).
2. Daftar di aplikasi dengan email Anda, lalu jalankan baris `insert into public.wp_admins ...` di bagian akhir berkas itu (ganti emailnya) pada SQL Editor Supabase.
3. Buka menu **Pemilik**, isi *Cara pembayaran* (rekening atau e-wallet), lalu simpan. Teks ini tampil ke pelanggan setelah mereka membuat tagihan.
4. Saat pelanggan transfer dan menulis kode `WP-XXXXXX`, cocokkan dengan mutasi Anda, lalu tekan **Setujui**. Premium aktif 30 hari per bulan dan menumpuk bila diperpanjang.
5. Harga ada di tabel `wp_billing` (kolom `price`). Pembatasan fitur dijalankan di aplikasi; data langganan sendiri hanya bisa diubah lewat fungsi server milik pemilik.

## Domain sendiri

Unggah folder ini, lalu di pengaturan domain hosting arahkan domain Anda ke situs ini. Setelah domain aktif, perbarui *Site URL* di langkah 1.

## Email kontak

Di `index.html`, isi `CONTACT_EMAIL` pada blok `CONFIG`. Alamat itu otomatis tampil di kaki halaman dan di kebijakan privasi. Jika kosong, bagian kontak disembunyikan.

## Catatan

Teks Kebijakan privasi dan Syarat penggunaan adalah draf berbahasa sederhana, bukan nasihat hukum. Mohon dibaca ulang dan disesuaikan sebelum dipakai untuk umum.
