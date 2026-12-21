# Orbit link previews

The website serves static 1200 × 630 JPEGs from `apps/website/public/art/orbit/`. The artboard, the gallery, and their scripts stay out of the site. Only link preview metadata references the cards.

## Review

Run these from the repository root with Node.

```sh
node apps/website/src/share/build.mjs --gallery
node tool/serve-site.mjs build/link-cards 8811
```

Open [the gallery](http://127.0.0.1:8811/) or the generated `build/link-cards/index.html` directly. Use the arrow keys to switch images and Escape to close a preview. To share the offline version, copy the whole `build/link-cards` folder.

## Regenerate

Rendering needs Playwright for Node and Chromium. The renderer uses the local Chrome installation on macOS when available. Set `CHROME_PATH` to select a different browser executable. All fonts, artwork and screenshots come from this repository.

```sh
# Render selected cards in the review folder.
node apps/website/src/share/build.mjs / /docs/ /docs/sdk/
# Render the complete set and update the website JPEGs after all renders succeed.
node apps/website/src/share/build.mjs --write
# Verify the generated docs, image dimensions, tags, page coverage and packaging.
node tool/build-docs.mjs --check
node --test test/site_share_test.mjs apps/website/src/redesigns/orbit.test.mjs
```

Edit the headline, illustration and landscape in `catalog.mjs`. A vertical bar marks the break before the accent line. Assign a subject to each new guide slug. The transparent sheets supply standalone illustrations. Their crop coordinates are in `card.js`. The backgrounds, device frames and app screenshots come from the Orbit site assets.

`tool/lib/share_images.mjs` maps paths and redirects to image URLs. The docs and book builders use that mapping. For a new standalone page, also put the corresponding Open Graph and Twitter tags in its HTML head. Keep personal link cards generic.

The full site package includes all the JPEGs. The marketing-only package includes the cards for its own pages. The web and Admin app HTML shells ship with their respective Flutter builds. The gallery does not deploy anything.
