# Snapdash

Gyors, minimalista kereső a Mac menüsorából. Natív Swift. Egyetlen külső része a terminálmotor (`Vendor/SwiftTerm`, MIT).

**Telepítés és frissítés:** `bash build.sh`

| Billentyű | Mit csinál |
|---|---|
| ⌘⇧Szóköz | nyit / zár (a menüsori ikonnál átállítható) |
| Enter | megnyitás |
| ⌘K | műveletek |
| ⌘Enter | megmutatás a Finderben |
| ⌘C | útvonal vagy eredmény másolása |
| Esc | törlés, majd bezárás |

**Apprács:** írd be, hogy `apps`. Szűrés: `apps ble`. Nyilakkal lépkedsz, Tab váltja a kategóriát.

**Terminál:** `term` + Tab. `term npm run dev` rögtön futtatja is. ⌘W, dupla Esc vagy üres sornál Backspace vissza a keresőhöz, ⌘T új fül, ⌘1–9 váltás, ⌘⇧W fül bezárása, ⌘K töröl, ⌘A a beírt sort jelöli ki, ⌘+ / ⌘− betűméret.
Mappán állva ⌘T ott nyitja meg. A shell az ablak bezárása után is fut tovább.

**Futó appok:** üres keresőnél ← →, vagy két ujjal oldalra húzás bárhol az ablak fölött, aztán Enter.
A képekhez képernyőfelvételi engedély kell; csak a memóriában vannak.

Tud még: `1200+27%`, `yt keresőszó`, `noctra.hu`, `sleep`, `dark mode` (magyarul is).

Az index csak a memóriában él. A használati adatok helye: `~/Library/Application Support/Snapdash/usage.json`.
A Library, a rejtett mappák és a `node_modules` kimarad.

**Gépállapot:** CPU, RAM és GPU a kereső mellett. Csak nyitott ablaknál mér, 2 másodpercenként.
A hőfokhoz dokumentálatlan Apple-hívás kell; ha egy frissítés elveszi, csak a hőfok tűnik el.
