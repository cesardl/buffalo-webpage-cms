# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Public product site and administrator for Buffalo Motors (motorcycles, mototaxis, cargo vans). UI text, domain names and identifiers are Spanish — keep new code Spanish to match (`producto`, `vehiculo`, `clase`, `ficha_tecnica`).

It began as a PHP 5.6 application using the removed `ext/mysql`, and was ported to PHP 8.3 over six steps on the `resucite-project` branch. The old application is gone; its behaviour survives as the golden master described below.

## Running it

No PHP or Composer on the host — everything runs through containers.

```
docker build -t buffalo-webpage:local .
docker run -d --name buffalo-webpage -p 8092:80 --add-host cesardl-desktop:host-gateway --env-file .env buffalo-webpage:local
```

`Buffalo\Config` throws naming every missing variable rather than defaulting, so a half-configured container fails at once instead of connecting somewhere unexpected.

The database is **MySQL 9.7** (`mysql:9.7.4.1`): the `mysql-v9` container, `cesardl-desktop:3314`. Other projects share that server. A new database takes two scripts, as root:

1. `database/buffalo_db_user.sql` creates `buffalo9_portal` and the account the application uses. It holds a `<password>` placeholder; its header has the one-line `sed` that fills it in.
2. `database/buffalo_data.sql` is the schema and seed. It declares its own encoding, so it needs no `--default-character-set`.

**The application signs in as `buffalo_user`, which may `SELECT`, `INSERT`, `UPDATE` and `DELETE` and nothing else.** Its password goes in `.env` (copy `.env.example`), which git ignores; never put it in a committed file.

Then run the two migrations, both idempotent:

- `bin/migrate-passwords.php` converts `usuario` to InnoDB, widens `passwd` to 255 (bcrypt needs 60) and hashes anything still in clear text.
- `bin/migrate-contacto.php` adds the `contacto` table to a database that predates the contact form. A database loaded from the seed already has it and the script says so.

On a database loaded from the seed they only hash the password, so `buffalo_user` can run them. On an older one they also `CREATE` and `ALTER`: run them as an account that may, and do the same for any migration added later.

A PHP 5.6 client cannot complete a `caching_sha2_password` handshake, which mattered before the port and no longer does; PDO on 8.3 handles it.

## Architecture

```
public/index.php   front controller: Container -> RouteTable -> Router -> Response
public/            everything served directly: the four static pages, css, js, images, ficha_tecnica
public/favicon.ico the logo, 16/32/48/64 in one .ico. It was a 1254px webp; ImageMagick
                   trimmed the black border, then wrote the four sizes. The administrator
                   keeps its own icon under public/administrator/.
src/Domain/        immutable final readonly value objects
src/Repository/    one interface per aggregate, with a Pdo* implementation beside it
src/Catalogo/      assembles what a public listing needs
src/Contacto/      the contact form's rules, as a pure validator
src/Panel/         what the panel's charts are made of, as value objects
src/Http/          Request, Response, Route, Router, Session, controllers
src/Security/      Authenticator
src/Upload/        FileValidator (pure, tested) + Uploader (needs a live request)
src/View/          Template and the escaping helpers
templates/         plain PHP templates
```

**URLs still end in `.php`** (`/productos_furgon.php`, `/administrator/index.php`). They are what is linked and bookmarked, and keeping them is what let the port be compared against the old application route for route. None exist as files, so Apache reaches them with `mod_rewrite` — `FallbackResource` does not work here, because for a path ending in `.php` the PHP handler claims the request and then fails to stat the script.

`/` and `/administrator` are directories, so that fallback never sees them: `/` would be answered by `DirectoryIndex`, which finds the front controller, and `/administrator` holds no index file at all. Both redirect (302) to the page itself, `/index.html` and `/administrator/index.php`, which are what the site links to anyway. The readiness probe is `/health.php`; it answers 503 when the database is unreachable, which is what makes it worth probing.

### Decisions worth not undoing

- **`Access` is a required argument on every `Route`**, with no default. The old application decided this per file and got it wrong on five endpoints, which were reachable with no session at all. `Admin` redirects to the login page; `AdminApi` returns 403, because redirecting an XHR call to an HTML form injects that form into the calling page as data.
- **Every POST needs a valid CSRF token**, the public login included. Exempting routes one at a time is how the session checks came to be missing.
- **Every listing query has an explicit `ORDER BY`.** None used to. The order they happened to return was not stable — writing to `producto` was enough to reorder the admin dashboard, which is how the golden master first caught it.
- **Uploads are checked by extension *and* by the bytes on disk, and stored under a generated name.** The old gate read the declared content type, which the caller picks, and kept the submitted filename; a script announced as an image landed in the web root executable.
- **The three public listings are one controller, one template and one table of vehicle ids.** They used to be three files differing by one hardcoded id.

### Front-end dependencies

jQuery **4.0.0** everywhere: vendored under `public/js/` for the public pages, loaded from `code.jquery.com` with an SRI hash in the administrator. Bootstrap **5.3.8** in the administrator, from jsDelivr. The Bootstrap bundle carries Popper, which the pages used to load separately *after* Bootstrap, where it was no use to it. Four of them were on the jQuery slim build, which has no `$.ajax`, so the dashboard's delete button was calling an undefined `$.post`.

The three plugins the public site had carried since 2011 are gone. Each one calls something jQuery has since removed — `$.browser`, `$.isFunction`, `$.trim` — so none of them could survive the upgrade:

- **jQuery Cycle** ran one slide transition between two images on the homepage. That is ten lines of `public/js/function.js` now.
- **SimpleModal** ran the product zoom. It is a `<dialog>` (`public/js/basic.js`), which brings the backdrop, Escape and the focus trap with it. `showDevModal(id)` keeps its name because the markup calls it from inline `onclick` attributes.
- **jquery.scroll.js** drew a scrollbar out of `<div>`s. It was never called: the only page with a `.css-scrollbar` element is the one page that does not load the file calling `.scrollbar()`. That panel is `overflow:auto`, so the browser draws the scrollbar.

`public/js/basic.js` needs no library, so the product listing loads none at all.

### The contact form

`contactanos.html` was a mockup: no `<form>`, every input named `textfield`, and the two buttons were images with nothing behind them. It posts now, and the page had to stop being a file on disk to do it — every POST is checked against the session's CSRF token, and a static file cannot carry one. The URL did not change.

- The page is `GET /contactanos.html`; the form posts to `POST /contactanos.php`, which answers JSON so the page can report the result without navigating away. The confirmation is a `<dialog>` built from the values the server echoes back, as text nodes: they are whatever a stranger typed.
- `ContactoValidator` is pure and holds `LIMITES`, which is both the column widths and the `maxlength` the template renders, so the form and the table cannot drift apart. Nombre, email and comentarios are required — without them there is nobody to answer and nothing to answer about. The browser is asked first (`required`, `type="email"`), and the server asks again, because the browser is not the only thing that can post here.
- A hidden `web` field is a honeypot. Anything that fills it gets an ordinary success back and nothing is written; saying what gave it away is how a bot learns not to do it again. **This is not a captcha**, and it stops only the laziest spam.
- Every table is `utf8mb4` / `utf8mb4_unicode_ci`. Until the move to MySQL 9 only `contacto` was, because `utf8` cannot hold anything outside the basic plane — an emoji in a comment would fail the insert outright.
- `fecha_registro` is `NOW()`, which is the *database* server's clock. Here that container runs five hours behind the application container, so the stamps are Lima time while PHP thinks in UTC. The dates are carried as the strings MySQL returns, never parsed into PHP's timezone, which would quietly shift every one of them.
- **A request is new until somebody attends it.** `estado` is `nueva` or `atendida`; attending one records `fecha_atencion` and `atendido_por`, and reopening clears both, so a waiting row never still claims it was handled. `atendido_por` holds a `usuario` id but declares no foreign key: `usuario` was MyISAM when the column was added, and InnoDB cannot point a constraint at a MyISAM table. The seed creates it as InnoDB now, so the constraint is possible; it has not been added. The inbox reads the name through a `LEFT JOIN`, because the name is what the screen shows.
- Requests are never edited and never deleted. The screen reads and resolves; the message is somebody's and the record of it is the point.

### The administrator console

Six standalone pages became one console: a 56px bar, a menu of two
maintenances, and a canvas. `templates/admin/_consola.php` is the shell;
every page buffers its own body with `ob_start()` and `require`s it, which is
the idiom `resultado.php` already used. `public/administrator/style/consola.css`
holds the tokens.

- **Google Cloud Console's grammar, Buffalo's accent.** Borders rather than
  shadows, 14px Roboto, dense tables, a tinted pill on the selected menu item.
  The accent is `#C5221F`, the logo's red pulled down to a weight that can sit
  under text; Google's blue would have made it a clone of the reference.
- **`bienvenido.php` answers the panel**, which is what sign-in lands on. The
  product table it used to show is `vehiculos.php`, in the menu beside the
  inbox. The menu holds exactly the two maintenances; the panel is reached
  through the title in the bar.
- **`View\Consola` supplies the chrome** — who is signed in, the menu's
  badge count, the CSRF token — so a controller asks in one line rather than
  passing four values to the shell. It is the one non-readonly service: the
  badge and the panel's own figures are the same two numbers, read once.
- **The charts are Chart.js 4.6.1**, loaded only on the panel, fed from a
  `<script type="application/json">` block the page renders and `panel.js`
  parses. Nothing is interpolated into executable JavaScript.
- **The bar chart is one stacked row per type, segmented by class**, so the
  hierarchy is the chart. Hue is the type and tint is the class — reds for
  motorcycles, amber for mototaxis, slate for vans. A ten-model catalogue
  makes short bars, so a plugin draws each row's total past the end of its
  stack; it hangs off the last dataset's bar, which in a stacked chart always
  ends at the total even where its own value is zero.
- **`PdoResumenRepository` holds the only `GROUP BY` in `src/`.** Everywhere
  else reads whole rows and counts them in PHP, which is right when the rows
  are then displayed and wrong when only the totals are wanted.
- **The console has its own icon**, `public/administrator/favicon.ico`, the
  same mark in greyscale so a tab belonging to the administrator is not
  mistaken for one belonging to the site. Desaturating it muddies the disc
  into the silhouette, since red and black share a luminance; it is built
  from the **red channel**, where the disc reads 243 and the animal 7.
- **Icons are Material Symbols Outlined**, subset by `icon_names` to the
  seven glyphs the console uses, with `display=block` so the ligature never
  flashes its own name before the font arrives.
- **The vehicle list says what a model has, not what it says.** The
  description ran to a paragraph a row and pushed the actions off the right
  edge; it is one click away under Editar. In its place three glyphs answer
  what the list is for -- photo, zoom gallery, colour combinations. Recorded
  and present are different things, and `Panel\Medios` stats the disk to
  tell them apart: amber means a row names a file that is not there, which
  is the data gap below, finally visible from inside the administrator.

### Database quirks translated at the repository boundary

- `colorproducto.id_color_1/2` are NOT NULL and store `0` for "no colour". `PdoColorRepository` maps that to `null` and uses `LEFT JOIN`, or a single-colour combination would vanish entirely.
- `producto.foto_zoom_1..4` are positional. `Producto::$fotosZoom` always holds four entries, empty ones included, because the admin form edits them by position; `fotosZoomPresentes()` is what a gallery wants.

### Data model

`vehiculo` (type) → `master` (class within a type) → `producto` (model) → `detalleproducto` (feature bullets, 6 slots in the UI) and `colorproducto` (4 one- or two-tone combinations, referencing `color`). `usuario` holds admin logins, and `contacto` the messages left on the public form; it stands on its own, with nothing pointing at it. The row counts are fixed in `FormDetallesController::FILAS` and `FormColoresController::FILAS`, read by both the form and the handler that receives it — they used to be separate literals in each.

## Tests

```
docker run --rm -v "$(pwd -W):/app" -w /app --network <net> -e BUFFALO_DB_... buffalo-webpage:local vendor/bin/phpunit
./tests/verify-golden.sh [base-url]
```

**PHPUnit** covers `src/`. `tests/Unit` needs nothing; `tests/Integration` skips itself without `BUFFALO_DB_*`, and its write tests run inside a transaction that is rolled back.

**The golden master** (`tests/golden/*.snap`) holds the exact output of all 43 read-only routes, captured from the PHP 5.6 application before it was retired, and updated deliberately twice since: at the cutover, for three reviewed differences, and for the jQuery 4 / Bootstrap 5 upgrade, which rewrote every `<script>` tag and renamed the Bootstrap classes in the administrator. `verify-golden.sh` recaptures and diffs byte for byte, exiting non-zero on drift; `capture-golden.sh` rewrites the snapshots and should only be run when a change is *meant* to alter output.

Values that vary per run are normalised at capture time, or every comparison would fail: the CSRF token becomes `CSRF_TOKEN`, redirects are recorded relative to the base URL, and Apache's own redirect body — which names the host, the port and the server version — loses the base URL and has its `<address>` line replaced. A capture taken from `http://127.0.0.1:8093` has to match one taken from `http://localhost:8092`, because CI serves the application on port 80. Snapshots are marked `-text` in `.gitattributes` so git stores them byte for byte.

`.github/workflows/ci.yml` runs both of these on every push, against a MySQL 9.7 service and the image that actually ships, signed in as `buffalo_user`.

**SonarQube Cloud** is the last step of the same workflow, on pull requests and on `master`. Its settings are in `sonar-project.properties`.

- It needs the `SONAR_TOKEN` repository secret and is skipped without it, as on fork and Dependabot pull requests.
- **Keep Automatic Analysis off in SonarQube Cloud**: the scan in CI fails while it is on.
- The tests run in the shipping image plus `pcov`, built on the spot; the image itself has no coverage driver. The repository is mounted at its own path there, because the report holds absolute paths and Sonar has to find the same files.
- **Coverage counts PHPUnit only, never the golden master.** The repositories are at 98% and the controllers at 0%, for 37% of `src/`. The quality gate the other projects use wants 80% on new code, so a pull request that adds much to a controller fails it unless it brings a unit test.
- Passwords stay off the command line in `ci.yml` (`MYSQL_PWD`, not `-p`). Sonar reports one there as a blocker, throwaway or not.

What the harness cannot see: it adds a CSRF token to every POST it sends, so a page whose own JavaScript forgets one still looks right in the snapshots. That is how the administrator's vehicle-class dropdown came to answer 403 for a while with all 32 routes still matching.

The `action*.php` endpoints are covered only signed out, where they exit before touching the database. Their successful write paths are exercised by hand, not pinned — that still wants integration tests.

`POST /contactanos.php` is deliberately **not** in the golden master for the same reason, only more so: the harness adds a token to every POST it sends, so capturing that route would store a contact message every time anyone ran it. Its rules live in `ContactoValidatorTest`, and the row it writes in `PdoContactoRepositoryTest`.

A failing `verify-golden.sh` on a developer machine usually means the database has moved, not the code: the snapshots render live data, so one product edited through the administrator is drift, and so is one contact request, since three admin snapshots pin the empty inbox.

**So capture against a throwaway database, never against the one you are working in.** Start `mysql:9.7.4.1` and an application container on a private network, run the two scripts in `database/`, run both `bin/migrate-*.php`, and point `capture-golden.sh` at that port. Every public snapshot comes back byte-identical that way, which is how the long-running local drift was shown to be data and nothing else. Re-capturing against a working database writes its test rows into the reference.

## Known gaps

- The new-product form's JavaScript compares `.val()` against `0`, so none of its validation alerts can fire. It behaved that way before the port, and making them fire changes what the administrator does.
- **SQL injection is gone** (everything is a prepared statement) and **passwords are hashed**, but the admin password in the seed is still `root`/`root`. Change it outside the repository.
- The successful write paths of the three `Guardar*` controllers have no automated coverage.
- **A product with colour combinations cannot be deleted.** `colorproducto` references it with `ON DELETE NO ACTION`, so MySQL refuses (error 1451), and every seeded product has colours. The page does not notice: the failure is answered with a 200, so `vehiculos.js` takes the row off the screen and it is back on the next load.
- **An uncaught exception is printed to the visitor**, stack trace and file paths included, with a 200. The image ships no `php.ini`, so `display_errors` is on. Posting bytes that are not UTF-8 to the contact form is enough to see it.
- **Nobody is told when a request arrives.** The inbox shows it and the menu counts it, but there is no email and no notification: somebody has to open the console to find out.
- **The contact form has no captcha and no rate limit.** The honeypot is a speed bump; anything deliberate will walk past it and can write rows as fast as it can post.
- **Four image paths in the data point at files that do not exist**, so B15, B12, B10 and B9 show broken zoom thumbnails, as do B15's three detail bullets. The rows name `images/zoom/productos_img1_small.jpg` and `_img2_small.jpg`, and the same two names under `images/detalle/`.

  Do not fix this by copying `public/images/productos_img1_small.jpg` and `_img2_small.jpg` into those directories. It was tried, and it works in the sense that every path resolves — but those two files are photographs of a blue cargo furgon, and all four models are motorcycles. A broken image is a visible defect; a van in the motorcycle listing is a confident lie. It needs real photographs for those four models, which is a content decision, or the rows repointed at images that already exist.
