import { ReactNode, useState } from "react";
import { Link, NavLink, Outlet, useLocation } from "react-router-dom";
import { useAuth } from "../lib/auth";
import { ROLE_LABEL } from "../lib/format";
import { TournamentSwitcher } from "../lib/tournament";

const logo = "./logo-192.png";

export function PublicLayout() {
  const { session, ctx } = useAuth();
  const nav = [
    ["/", "Início"], ["/ao-vivo", "Ao vivo"], ["/jogos", "Jogos"], ["/classificacao", "Classificação"], ["/chaveamento", "Chaveamento"],
    ["/artilharia", "Artilharia"], ["/times", "Times"], ["/estatisticas", "Estatísticas"], ["/regulamento", "Regulamento"], ["/historico", "Histórico"],
  ];
  return (
    <>
      <header className="pub-head">
        <div className="inner">
          <Link to="/" className="brand"><img src={logo} alt="" />Kings of the Court</Link>
          <nav className="pub-nav" aria-label="Portal">
            {nav.map(([to, label]) => <NavLink key={to} to={to} end={to === "/"}>{label}</NavLink>)}
          </nav>
          <div className="row nowrap" style={{ marginLeft: "auto" }}>
            <TournamentSwitcher />
            {session && ctx ? <Link className="btn sm" to="/painel">Minha área</Link> : <Link className="btn secondary sm" to="/entrar">Entrar</Link>}
          </div>
        </div>
      </header>
      <main className="container"><Outlet /></main>
      <nav className="bottom-nav" aria-label="Atalhos">
        {[["/", "Início", "⌂"], ["/ao-vivo", "Ao vivo", "▶"], ["/jogos", "Jogos", "◷"], ["/classificacao", "Tabela", "≡"], ["/chaveamento", "Chave", "⊢"], ["/artilharia", "Gols", "●"]].map(([to, label, ic]) => (
          <NavLink key={to} to={to} end={to === "/"}><span aria-hidden="true">{ic}</span>{label}</NavLink>
        ))}
      </nav>
    </>
  );
}

type Item = [string, string] | string;   // [path, label] or group title

export function AppLayout({ items, title }: { items: Item[]; title: string }) {
  const { ctx, signOut } = useAuth();
  const [open, setOpen] = useState(false);
  const loc = useLocation();
  return (
    <div className="app">
      {open && <div className="scrim" onClick={() => setOpen(false)} />}
      <aside className={`side${open ? " open" : ""}`} aria-label="Menu">
        <div className="top"><Link to="/" className="brand"><img src={logo} alt="" />Kings of the Court</Link></div>
        <nav onClick={() => setOpen(false)}>
          {items.map((it, i) => typeof it === "string"
            ? <div key={i} className="grp">{it}</div>
            : <NavLink key={it[0]} to={it[0]} end>{it[1]}</NavLink>)}
          <div className="grp">Portal</div>
          <NavLink to="/" end>Ver portal público</NavLink>
        </nav>
        <div className="me">
          <div className="grow">
            <div className="ellipsis" style={{ fontWeight: 600 }}>{ctx?.profile.full_name || ctx?.profile.email}</div>
            <div className="muted small">{ctx ? ROLE_LABEL[ctx.role] : ""}</div>
          </div>
          <button className="btn ghost sm" onClick={signOut}>Sair</button>
        </div>
      </aside>
      <div className="app-main">
        <header className="app-head">
          <button className="btn ghost sm menu-btn" onClick={() => setOpen(true)} aria-label="Abrir menu">☰</button>
          <span className="over" style={{ color: "var(--silver)" }}>{title}</span>
          <div style={{ marginLeft: "auto" }}><TournamentSwitcher /></div>
        </header>
        <div className="app-body" key={loc.pathname}><Outlet /></div>
      </div>
    </div>
  );
}

export function PageHead({ over, title, actions, children }: { over?: string; title: string; actions?: ReactNode; children?: ReactNode }) {
  return (
    <div className="row between" style={{ alignItems: "flex-end" }}>
      <div className="stack" style={{ gap: 6 }}>
        {over && <span className="over">{over}</span>}
        <h1>{title}</h1>
        {children}
      </div>
      {actions && <div className="row">{actions}</div>}
    </div>
  );
}
