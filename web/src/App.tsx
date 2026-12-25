import { ReactNode, useEffect } from "react";
import { Navigate, Route, Routes, useLocation, useNavigate } from "react-router-dom";
import { useAuth } from "./lib/auth";
import { isConfigured } from "./lib/supabase";
import { TournamentProvider } from "./lib/tournament";
import { AppLayout, PublicLayout } from "./components/layouts";
import { Empty, Loading, ToastProvider } from "./components/ui";
import * as P from "./pages/public";
import { ForgotPage, LoginPage, PanelRouter, SetPasswordPage } from "./pages/auth";
import { RegistrationPage } from "./pages/public/Registration";
import { RegistrationsAdmin } from "./pages/admin/Registrations";
import { AdminDashboard } from "./pages/admin/Dashboard";
import { TournamentEditor, TournamentsList } from "./pages/admin/Tournaments";
import { ParticipantsAdmin, TeamsAdmin } from "./pages/admin/Teams";
import { DrawAdmin, LiveMatch, MatchesAdmin, StandingsAdmin } from "./pages/admin/Competition";
import { BroadcastAdmin } from "./pages/admin/Broadcast";
import { OutputPage } from "./pages/broadcast/Output";
import { LivePage } from "./pages/public/Live";
import { AnnouncementsAdmin, AuditAdmin, RequestsAdmin, UsersAdmin } from "./pages/admin/Management";
import { MyAnnouncements, MyMatches, MyParticipants, MyProfile, MyRoster, TeamDashboard, useMyTeam } from "./pages/team";

/** UX guard only — the database enforces every permission regardless. */
function Guard({ roles, children }: { roles: string[]; children: ReactNode }) {
  const { session, ctx, loading } = useAuth();
  if (loading || (session && !ctx)) return <div className="center-page"><Loading /></div>;
  if (!session || !ctx) return <Navigate to="/entrar" replace />;
  if (!roles.includes(ctx.role)) return <Navigate to="/painel" replace />;
  return <>{children}</>;
}

function TeamArea() {
  const { isCaptain } = useMyTeam();
  const items: ([string, string] | string)[] = [
    "Meu time", ["/area", "Início"], ["/area/perfil", "Meu perfil"], ["/area/elenco", "Meu elenco"],
    ...(isCaptain ? [["/area/participantes", "Participantes"] as [string, string]] : []),
    ["/area/jogos", "Meus jogos"], ["/area/avisos", "Avisos"],
    "Campeonato", ["/sorteio", "Sorteio"], ["/classificacao", "Classificação"], ["/chaveamento", "Chaveamento"], ["/artilharia", "Artilharia"], ["/estatisticas", "Estatísticas"], ["/regulamento", "Regulamento"],
  ];
  return <AppLayout items={items} title={isCaptain ? "Área do capitão" : "Área do jogador"} />;
}

function AdminArea() {
  const { ctx } = useAuth();
  const admin = ctx?.role === "admin";
  const items: ([string, string] | string)[] = admin ? [
    "Geral", ["/admin", "Dashboard"], ["/admin/campeonatos", "Campeonatos"],
    "Equipes", ["/admin/inscricoes", "Inscrições e pagamentos"], ["/admin/times", "Times"], ["/admin/participantes", "Jogadores e participantes"],
    "Competição", ["/admin/sorteio", "Sorteio"], ["/admin/jogos", "Jogos e resultados"], ["/admin/transmissao", "Transmissão ao vivo"], ["/admin/classificacao", "Classificação"],
    "Comunicação", ["/admin/avisos", "Avisos"], ["/admin/solicitacoes", "Solicitações"],
    "Sistema", ["/admin/usuarios", "Usuários"], ["/admin/auditoria", "Auditoria"],
  ] : [
    "Operação", ["/admin", "Dashboard"], ["/admin/jogos", "Jogos e resultados"], ["/admin/transmissao", "Transmissão ao vivo"], ["/admin/classificacao", "Classificação"],
  ];
  return <AppLayout items={items} title={admin ? "Administração" : "Operação de jogos"} />;
}

/** After an invite / recovery link the user must create a password first. */
function PasswordGate() {
  const { session } = useAuth();
  const nav = useNavigate();
  const loc = useLocation();
  useEffect(() => {
    if (session && sessionStorage.getItem("kotc_need_password") && loc.pathname !== "/definir-senha") nav("/definir-senha", { replace: true });
  }, [session, loc.pathname, nav]);
  return null;
}

export default function App() {
  const loc = useLocation();
  if (!isConfigured) return <div className="center-page"><Empty title="Configuração pendente" message="Defina VITE_SUPABASE_URL e VITE_SUPABASE_ANON_KEY (veja web/.env.example)." /></div>;
  if (loc.pathname.includes("access_token") || loc.pathname.includes("error_description")) {
    return <div className="center-page"><Loading /></div>;     // supabase-js is consuming the auth link
  }
  // Graphics for OBS/vMix: nothing else of the app is loaded around it.
  const output = /^\/saida\/([^/]+)$/.exec(loc.pathname);
  if (output) return <OutputPage outputKey={output[1]} preview={loc.search.includes("previa")} />;
  return (
    <ToastProvider>
      <TournamentProvider>
        <PasswordGate />
        <Routes>
          <Route element={<PublicLayout />}>
            <Route index element={<P.Home />} />
            <Route path="jogos" element={<P.MatchesPage />} />
            <Route path="jogo/:id" element={<P.MatchPage />} />
            <Route path="classificacao" element={<P.StandingsPage />} />
            <Route path="chaveamento" element={<P.BracketPage />} />
            <Route path="artilharia" element={<P.ScorersPage />} />
            <Route path="times" element={<P.TeamsPage />} />
            <Route path="time/:id" element={<P.TeamPage />} />
            <Route path="estatisticas" element={<P.StatsPage />} />
            <Route path="regulamento" element={<P.RulesPage />} />
            <Route path="campeao" element={<P.ChampionPage />} />
            <Route path="historico" element={<P.HistoryPage />} />
            <Route path="sorteio" element={<P.DrawPublicPage />} />
            <Route path="ao-vivo/:slug?" element={<LivePage />} />
            <Route path="inscricao/:slug" element={<RegistrationPage />} />
          </Route>
          <Route path="entrar" element={<LoginPage />} />
          <Route path="recuperar-senha" element={<ForgotPage />} />
          <Route path="definir-senha" element={<SetPasswordPage />} />
          <Route path="painel" element={<PanelRouter />} />

          <Route path="admin" element={<Guard roles={["admin", "operator"]}><AdminArea /></Guard>}>
            <Route index element={<AdminDashboard />} />
            <Route path="jogos" element={<MatchesAdmin />} />
            <Route path="jogo/:id" element={<LiveMatch />} />
            <Route path="classificacao" element={<StandingsAdmin />} />
            <Route path="transmissao" element={<BroadcastAdmin />} />
            <Route path="campeonatos" element={<Guard roles={["admin"]}><TournamentsList /></Guard>} />
            <Route path="campeonato/:id" element={<Guard roles={["admin"]}><TournamentEditor /></Guard>} />
            <Route path="times" element={<Guard roles={["admin"]}><TeamsAdmin /></Guard>} />
            <Route path="participantes" element={<Guard roles={["admin"]}><ParticipantsAdmin /></Guard>} />
            <Route path="participantes/:teamId" element={<Guard roles={["admin"]}><ParticipantsAdmin /></Guard>} />
            <Route path="sorteio" element={<Guard roles={["admin"]}><DrawAdmin /></Guard>} />
            <Route path="inscricoes" element={<Guard roles={["admin"]}><RegistrationsAdmin /></Guard>} />
            <Route path="avisos" element={<Guard roles={["admin"]}><AnnouncementsAdmin /></Guard>} />
            <Route path="solicitacoes" element={<Guard roles={["admin"]}><RequestsAdmin /></Guard>} />
            <Route path="usuarios" element={<Guard roles={["admin"]}><UsersAdmin /></Guard>} />
            <Route path="auditoria" element={<Guard roles={["admin"]}><AuditAdmin /></Guard>} />
          </Route>

          <Route path="area" element={<Guard roles={["captain", "player", "admin", "operator"]}><TeamArea /></Guard>}>
            <Route index element={<TeamDashboard />} />
            <Route path="perfil" element={<MyProfile />} />
            <Route path="elenco" element={<MyRoster />} />
            <Route path="participantes" element={<MyParticipants />} />
            <Route path="jogos" element={<MyMatches />} />
            <Route path="avisos" element={<MyAnnouncements />} />
          </Route>
          <Route path="*" element={<div className="center-page"><Empty title="Página não encontrada" action={<a className="btn" href="#/">Ir para o início</a>} /></div>} />
        </Routes>
      </TournamentProvider>
    </ToastProvider>
  );
}
