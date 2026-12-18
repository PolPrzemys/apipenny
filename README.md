# TokenPulse — $0 Auto-Updating AI Pricing & Cost Calculator Site

A **100% free, zero-maintenance programmatic static site** that tracks live AI/LLM API pricing, builds SEO pages for every model & head-to-head comparison, calculates monthly API bills, and updates itself automatically every 12 hours via **GitHub Actions + GitHub Pages**.

## What It Automates For $0/month
- **Live Data Sync (`-FetchLive`):** Pulls real-time pricing, context limits, and new models from OpenRouter's free public API (`https://openrouter.ai/api/v1/models`) — no API key required.
- **Auto-Changelog & RSS Feed (`feed.xml`):** Automatically detects newly launched models and >10% price drops and publishes an RSS feed you can wire into free social auto-posters (IFTTT, dlvr.it, Make, Buffer).
- **Programmatic SEO Pages:** Auto-generates:
  - Live filterable/sortable pricing index (`index.html`)
  - Interactive monthly/annual cost calculator with CSV export (`calculator/`)
  - Free LLM APIs directory (`free-models/`)
  - Provider hub pages (`providers/<provider>/`)
  - Individual model pricing pages with JSON-LD schema (`models/<slug>/`)
  - Head-to-head comparison pages (`compare/<a-vs-b>/`)
  - `sitemap.xml`, `robots.txt`, and public `data/models.json`

---

## 10-Minute $0 Launch Checklist

### 1. Push to GitHub (Free)
Create a new **public** repository named `tokenpulse` on GitHub (free GitHub Pages requires a public repo on the free plan), then run in this folder:

```powershell
git remote add origin https://github.com/YOUR_GITHUB_USERNAME/tokenpulse.git
git branch -M main
git push -u origin main
```

### 2. Enable GitHub Pages (1 Click)
1. Open your repo on GitHub → **Settings** → **Pages**.
2. Under **Build and deployment → Source**, select **GitHub Actions**.
3. Go to the **Actions** tab → click **Auto-Update AI Pricing & Deploy Site** → **Run workflow**.
4. In ~30 seconds, your live site will be online at `https://YOUR_GITHUB_USERNAME.github.io/tokenpulse/` and will auto-update itself every 12 hours forever.

### 3. Submit to Google Search Console (Free Organic Traffic)
1. Go to [Google Search Console](https://search.google.com/search-console) and add your site URL.
2. Submit your sitemap URL: `https://YOUR_GITHUB_USERNAME.github.io/tokenpulse/sitemap.xml`.

### 4. Plug In Free Monetization (`site.config.json`)
Edit `site.config.json` once you sign up for free affiliate/ad programs and push — GitHub Actions automatically injects them across every page:
- **Affiliate programs (works immediately from Day 1, no traffic minimum):**
  - Cloud GPU / hosting referrals (e.g., RunPod, DigitalOcean, Vultr, Hetzner) → paste your referral links in `monetization.sponsorBanner.ctaUrl` and `monetization.affiliateLinks`.
- **Display ads (once traffic grows):**
  - **Google AdSense:** paste your `ca-pub-...` ID in `monetization.adsensePublisherId` + slot IDs.
  - **EthicalAds** (great for developer/AI traffic): paste your publisher slug in `monetization.ethicalAdsPublisher`.

### 5. Optional: $0 Auto-Posting Traffic Loop
Connect `https://YOUR_GITHUB_USERNAME.github.io/tokenpulse/feed.xml` to a free RSS-to-social applet (IFTTT, dlvr.it, or Bluesky/X RSS bridge). Whenever a new AI model launches or drops in price, it posts automatically with a link back to your page.

---

## Local Build Command (Windows)
Preview locally anytime without installing Node or Python:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build.ps1
```

Then open `docs\index.html` in your browser.
