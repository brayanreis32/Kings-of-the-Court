export type Role = "admin" | "operator" | "captain" | "player";

export interface Tournament {
  id: string; name: string; slug: string; edition: number; description: string | null; logo_url: string | null;
  banner_url: string | null; venue: string | null; start_date: string | null; end_date: string | null;
  registration_fee: number | null; max_teams: number; format: string; status: string; is_published: boolean;
  rules: { content?: string; document_path?: string }; settings: Record<string, any>; champion_team_id: string | null;
  created_at: string;
}
export interface Team {
  id: string; tournament_id: string; name: string; short_name: string; logo_url: string | null; status: string;
  seed: number | null; group_name: string | null; captain_profile_id: string | null; club_id: string | null;
}
export interface VMatch {
  id: string; tournament_id: string; round_id: string | null; match_number: number | null; stage: string; group_name: string | null;
  bracket_position: number | null; home_team_id: string | null; away_team_id: string | null; home_source: string | null;
  away_source: string | null; scheduled_at: string | null; venue: string | null; status: string; home_score: number | null;
  away_score: number | null; home_penalties: number | null; away_penalties: number | null; decided_by: string | null;
  winner_team_id: string | null; next_match_id: string | null; notes: string | null; finalized_at: string | null;
  round_name: string | null; stage_type: string | null; round_order: number | null;
  home_team_name: string | null; home_team_short: string | null; home_team_logo: string | null;
  away_team_name: string | null; away_team_short: string | null; away_team_logo: string | null;
  tournament_name: string; tournament_slug: string;
}
export interface VStanding {
  id: string; tournament_id: string; team_id: string; group_name: string | null; position: number; played: number; wins: number;
  draws: number; losses: number; goals_for: number; goals_against: number; goal_difference: number; points: number;
  yellow_cards: number; red_cards: number; form: string[]; team_name: string; team_short: string; team_logo: string | null; efficiency: number;
}
export interface VScorer {
  tournament_id: string; player_id: string; team_id: string; goals: number; rank: number; player_name: string;
  player_photo: string | null; team_name: string; team_short: string; team_logo: string | null; jersey_number: number | null;
}
export interface VEvent {
  id: string; match_id: string; team_id: string; player_id: string | null; event_type: string; minute: number | null;
  description: string | null; player_name: string | null; team_short: string; jersey_number: number | null; created_at: string;
  assist_player_id?: string | null; assist_player_name?: string | null; assist_jersey_number?: number | null;
}
export interface VPlayerStats {
  roster_id: string; tournament_id: string; team_id: string; player_id: string; jersey_number: number | null; position: string | null;
  roster_status: string; player_name: string; player_photo: string | null; profile_id: string | null; team_name: string;
  team_short: string; team_logo: string | null; matches_played: number; goals: number; own_goals: number; yellow_cards: number; red_cards: number; assists?: number;
}
export interface Announcement {
  id: string; tournament_id: string | null; title: string; content: string; category: string; audience: string;
  team_id: string | null; pinned: boolean; published: boolean; published_at: string | null; created_at: string;
}
export interface MyContext {
  profile: { id: string; full_name: string; email: string; role: Role; avatar_url: string | null; phone: string | null; is_active: boolean };
  role: Role;
  home: string;
  player: { id: string; full_name: string; photo_url: string | null } | null;
  participations: { tournament_id: string; tournament_name: string; edition: number; team_id: string; team_name: string;
    team_logo_url: string | null; roster_id: string; jersey_number: number | null; position: string | null; roster_status: string }[];
  captain_of: { team_id: string; team_name: string; team_logo_url: string | null; tournament_id: string; tournament_name: string; edition: number; is_primary: boolean }[];
}
