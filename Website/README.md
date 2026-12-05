# routefm.com

The RouteFM website: a static [Astro](https://astro.build) site deployed by Cloudflare Pages.

- `npm install`, then `npm run dev` (local server) or `npm run build` (output in `dist/`).
- Pages: `src/pages/` — `privacy.md` and `support.md` are the App Store Connect Privacy Policy and Support URLs; keep the privacy text in line with what the app actually does.
- Shared facts (support email, tagline): `src/site.ts`.
- Cloudflare Pages settings: root directory `Website`, build command `npm run build`, output `dist`, build watch paths `Website/*`. Node version comes from `.node-version`.
