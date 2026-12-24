# p2prc.org

`tools/ci/package_web.sh` lays the site out, and `pages.yml` deploys it when a release is published:

- `/`: the splash page (`site/`), plain HTML and CSS.
- `/app/`: the web client (`applications/p2prc_web`). Through 0.5 it was at `/`.

An address at `/` with a query or a fragment goes on to `/app/` with both kept, so invites and handoff links from
before the move still open the client. So does a copy added to a home screen. `/assets/` goes there too: the
client's manifest used to name it as the start address.

## What the client keeps, and why the move carried nothing over

Everything belongs to the origin, whatever the path:

- `localStorage`, `p2prc:*`: the identity and recovery phrase (sealed), contacts, groups, messages, receipts, nodes;
- IndexedDB `convo-secrets`: the key that seals them;
- `sessionStorage`, `p2prc:slot`: which identity a tab uses.

Isomer also keeps an app's files (`FileManager`) in IndexedDB `isomer-files`. A page that doesn't name itself has them
kept under the address of its `app.wasm`, but P2PRC writes none.

So the domain must stay p2prc.org: another domain would be another origin, with none of this.
