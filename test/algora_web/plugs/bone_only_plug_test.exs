defmodule AlgoraWeb.Plugs.BoneOnlyPlugTest do
  use AlgoraWeb.ConnCase, async: false

  setup do
    Application.put_env(:algora, :bone_only, true)
    on_exit(fn -> Application.put_env(:algora, :bone_only, false) end)
  end

  test "serves the pages fed by BONE", %{conn: conn} do
    assert conn |> get("/") |> redirected_to() == "/projects"
    for path <- ["/projects", "/bounties", "/leaderboard", "/health"], do: assert(get(conn, path).status == 200, path)
  end

  test "the bounty list has no minimum amount", %{conn: conn} do
    {:ok, _} = Algora.BoneFixtures.send_state()
    assert conn |> get("/bounties") |> html_response(200) =~ "Choisir la langue"
  end

  test "a line of BONE opens the page of its task", %{conn: conn} do
    {:ok, _} = Algora.BoneFixtures.send_state()
    url = fn title -> Algora.Repo.get_by!(Algora.Workspace.Ticket, title: title).url end

    for {mail, title} <- [
          # The task itself, one of its approaches, the first patch of a series, another one.
          {"t4@x.org", "Corriger une faute"},
          {"T4@x.org", "Corriger une faute"},
          {"t1b@x.org", "Exporter la liste"},
          {"s1@x.org", "Corriger une faute"},
          {"s2-b/1@x.org", "Corriger une faute"}
        ] do
      assert conn |> get("/bone/mail/#{mail}") |> redirected_to() == url.(title), mail
    end

    for path <- ["/bone/mail/inconnu@x.org", "/bone/mail/", "/bone/mail"], do: assert(get(conn, path).status == 404, path)
  end

  test "the visitor's address is sent to nobody", %{conn: conn} do
    # Without the BONE mode, this public address would be looked up on an outside service.
    conn = conn |> put_req_header("x-forwarded-for", "192.0.2.7") |> get("/projects")
    assert conn.status == 200
    assert get_session(conn, "ipinfo") == nil
  end

  test "closes everything else, webhooks and unknown routes included", %{conn: conn} do
    for path <-
          ~w(/auth/signup /callbacks/stripe/return /hire /preview /acme /acme/dashboard /acme/settings /acme/bounties/new
                   /acme/jobs /callbacks/github/oauth /set_context/personal /og/x /api/shields/acme/bounties /user/settings
                   /asset/x /storage/x) do
      assert get(conn, path).status == 404, path
    end

    for path <- ~w(/ /projects /webhooks/github /webhooks/stripe /api/store_session) do
      assert post(conn, path, %{}).status == 404, path
    end
  end

  test "changes nothing when it is off", %{conn: conn} do
    Application.put_env(:algora, :bone_only, false)
    assert get(conn, "/auth/login").status == 200
  end
end
