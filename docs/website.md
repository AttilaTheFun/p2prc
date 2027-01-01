# p2prc.org

`tools/ci/package_web.sh` lays the site out, and `release.yml` (`kind: pages`) deploys it when a release is published:

- `/`: the splash page (`site/`), plain HTML and CSS.
- `/app/`: the web client (`applications/p2prc_web`). Through 0.5 it was at `/`.

An address at `/` with a query or a fragment goes on to `/app/` with both kept, so invites and handoff links from
before the move still open the client. So does a copy added to a home screen. `/assets/` goes there too: the
client's manifest used to name it as the start address. A browser took the installed app's identity from that
address, so the manifest's `id` stays `/assets/`: with another, an installed copy would become a second app.

No version has registered a service worker or a push subscription, so none can keep an old page alive.

## What the client keeps, and why the move carried nothing over

Everything belongs to the origin, whatever the path:

- `localStorage`, `p2prc:*`: the identity and recovery phrase (sealed), contacts, groups, messages, receipts, nodes;
- IndexedDB `convo-secrets`: the key that seals them;
- `sessionStorage`, `p2prc:slot`: which identity a tab uses.

Isomer also keeps an app's files (`FileManager`) and `UserDefaults` in IndexedDB `isomer-files`, under the page's
`bundleIdentifier`, or under the address of its `app.wasm` if it gives none. Through 0.5 the client gave none and
wrote none; it is now `com.LoganShire.P2PRC`. Changing that name would start its files and defaults empty.

So the domain must stay p2prc.org: another domain would be another origin, with none of this.
