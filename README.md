# Depot Damai

Aplikasi web manajemen depot air minum: website pelanggan, pemesanan WhatsApp, dashboard admin, transaksi penjualan, inventaris galon, peminjaman dan pengembalian.

## Stack
- React + Vite + TypeScript
- Tailwind CSS v4
- Supabase Auth + PostgreSQL
- GitHub Pages

## Environment
Salin `.env.example` menjadi `.env.local` lalu isi:
- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_ANON_KEY` (publishable key)
- `VITE_WHATSAPP_NUMBER` (format internasional, contoh 62812...)

Jangan pernah memasukkan service_role key ke frontend.

## Development
```bash
npm install
npm run dev
```

## Deployment
GitHub Actions membangun dan menerbitkan folder `dist` ke GitHub Pages. Tambahkan tiga repository secrets di Settings > Secrets and variables > Actions. Aktifkan Pages dengan source GitHub Actions.
