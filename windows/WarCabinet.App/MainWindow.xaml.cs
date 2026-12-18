using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using WarCabinet.Core;

namespace WarCabinet.App;

public partial class MainWindow : Window
{
    private readonly CampaignStore _store = CampaignStore.Default;
    private List<Campaign> _campaigns = [];
    private List<Order> _orders = [];
    private AppSettings _settings = AppSettings.Default();
    private Campaign? _active;
    private Briefing? _briefing;
    private Department _department = Department.ChiefOfStaff;
    private readonly CollectionSession _session = new();
    private readonly ScreenCaptureService _capture = new();
    private LanShare? _lanShare;

    public MainWindow()
    {
        InitializeComponent();
        Loaded += OnLoaded;
        Closing += (_, _) => _lanShare?.Dispose();
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        UnitCatalogueRegistry.Initialise(
            UnitCatalogue.FromFile(Path.Combine(AppContext.BaseDirectory, "Resources", "unit-catalogue.txt")));
        var catalogue = UnitCatalogueRegistry.Shared;

        foreach (var unit in catalogue.UnitNames)
        {
            AttackerUnit.Items.Add(unit);
            DefenderUnit.Items.Add(unit);
        }
        AttackerUnit.SelectedIndex = 0;
        DefenderUnit.SelectedIndex = 0;
        AttackerLevel.Text = "3";
        DefenderLevel.Text = "3";
        DefenderCount.Text = "10";
        AttackerCount.Text = "10";

        foreach (var terrain in new[] { "Plains", "Hills", "Mountains", "Forest", "Urban" })
        {
            AttackerTerrain.Items.Add(terrain);
            DefenderTerrain.Items.Add(terrain);
        }
        AttackerTerrain.SelectedIndex = 0;
        DefenderTerrain.SelectedIndex = 0;
        AttackerFort.Text = "0";
        DefenderFort.Text = "0";

        foreach (var doctrine in new[] { "Allies", "Axis", "Comintern", "Pan-Asian" })
        {
            DoctrineCombo.Items.Add(doctrine);
            NewCampaignDoctrine.Items.Add(doctrine);
        }
        DoctrineCombo.SelectedIndex = 0;
        NewCampaignDoctrine.SelectedIndex = 0;

        foreach (var stance in new[]
                 {
                     "Mutual Engagement", "Attacker vs. Defender", "Air Strike", "Air Patrol",
                 })
            StanceCombo.Items.Add(stance);
        StanceCombo.SelectedIndex = 0;

        IterationsBox.Text = _settings.SimulationIterations.ToString();
        SeedBox.Text = "24301";

        foreach (var department in DepartmentInfo.All)
            DepartmentList.Items.Add(department.ToWire());
        DepartmentList.SelectedIndex = 0;

        _settings = _store.LoadSettings();
        _campaigns = _store.LoadCampaigns().ToList();
        RefreshCampaigns();
        RefreshSettings();
        SetStatus($"Catalogue: {catalogue.Records.Count} records · {catalogue.UnitNames.Count} unit types.");
    }

    // MARK: Campaigns

    private void RefreshCampaigns()
    {
        var selected = _active?.Id;
        CampaignCombo.Items.Clear();
        foreach (var campaign in _campaigns)
            CampaignCombo.Items.Add($"{campaign.Name} (Day {campaign.Nation.DayOfGame})");

        if (_campaigns.Count == 0)
        {
            _active = null;
            _orders = [];
            _briefing = null;
            RefreshOrderList();
            RefreshDashboard();
            return;
        }

        var index = selected is null ? 0 : Math.Max(0, _campaigns.FindIndex(c => c.Id == selected));
        CampaignCombo.SelectedIndex = Math.Min(index, _campaigns.Count - 1);
    }

    private void OnCampaignSelected(object sender, SelectionChangedEventArgs e)
    {
        var index = CampaignCombo.SelectedIndex;
        if (index < 0 || index >= _campaigns.Count) return;
        SelectCampaign(_campaigns[index]);
    }

    private void SelectCampaign(Campaign campaign)
    {
        _active = campaign;
        _orders = _store.LoadOrders(campaign.Id);
        _briefing = null;
        DoctrineCombo.SelectedIndex = Array.IndexOf(
            new[] { Doctrine.Allies, Doctrine.Axis, Doctrine.Comintern, Doctrine.PanAsian },
            campaign.Nation.Doctrine);
        DayBox.Text = campaign.Nation.DayOfGame.ToString();
        RefreshOrderList();
        RefreshDashboard();
        RefreshCabinet();
        RefreshReports();
        SetStatus($"Round: {campaign.Name}");
    }

    private void OnAddCampaign(object sender, RoutedEventArgs e)
    {
        var name = string.IsNullOrWhiteSpace(NewCampaignName.Text)
            ? $"Round {_campaigns.Count + 1}"
            : NewCampaignName.Text.Trim();
        var doctrine = (Doctrine)Math.Max(0, NewCampaignDoctrine.SelectedIndex);
        var campaign = Campaign.Create(name, doctrine);
        _campaigns.Insert(0, campaign);
        _store.Save(campaign);
        NewCampaignName.Text = string.Empty;
        RefreshCampaigns();
        SelectCampaign(campaign);
    }

    private void OnDeleteCampaign(object sender, RoutedEventArgs e)
    {
        if (_active is null) return;
        _store.Delete(_active.Id);
        _campaigns.RemoveAll(c => c.Id == _active.Id);
        _active = null;
        RefreshCampaigns();
        SetStatus("Campaign deleted.");
    }

    private void OnApplyNation(object sender, RoutedEventArgs e)
    {
        if (_active is null) return;
        _active.Nation.DayOfGame = int.TryParse(DayBox.Text, out var day) ? Math.Max(1, day) : _active.Nation.DayOfGame;
        _active.Nation.Doctrine = (Doctrine)Math.Max(0, DoctrineCombo.SelectedIndex);
        _store.Save(_active);
        RefreshCampaigns();
        RefreshDashboard();
        SetStatus($"Day {_active.Nation.DayOfGame}, doctrine {_active.Nation.Doctrine.ToWire()}.");
    }

    private void OnAddObjective(object sender, RoutedEventArgs e)
    {
        if (_active is null) return;
        var text = ObjectiveBox.Text.Trim();
        if (text.Length == 0) return;
        _active.Objectives.Add(text);
        _store.Save(_active);
        ObjectiveBox.Text = string.Empty;
        RefreshDashboard();
        SetStatus("Objective added.");
    }

    // MARK: Cabinet

    private void OnConvene(object sender, RoutedEventArgs e)
    {
        if (_active is null)
        {
            SetStatus("Create or select a campaign first.");
            return;
        }
        _briefing = Cabinet.Convene(_active);
        var drafted = Cabinet.DraftOrders(_briefing, _orders, _settings);
        if (drafted.Count > 0)
        {
            _orders.InsertRange(0, drafted);
            _store.SaveOrders(_orders, _active.Id);
        }
        RefreshDashboard();
        RefreshCabinet();
        RefreshOrderList();
        RefreshReports();
        SetStatus(_settings.EmergencyStopEngaged
            ? "Cabinet met. Emergency stop is engaged — no orders drafted."
            : $"Cabinet met: {_briefing.OpenFindings.Count} findings, {drafted.Count} new orders.");
    }

    private void OnDepartmentSelected(object sender, SelectionChangedEventArgs e)
    {
        var index = DepartmentList.SelectedIndex;
        if (index < 0 || index >= DepartmentInfo.All.Length) return;
        _department = DepartmentInfo.All[index];
        RefreshCabinet();
    }

    private void RefreshCabinet()
    {
        DepartmentTitle.Text = _department.ToWire();
        DepartmentRemit.Text = _department.Remit();
        FindingsList.Items.Clear();
        if (_briefing is null) return;
        foreach (var finding in _briefing.Findings.Where(f => f.Department == _department))
        {
            FindingsList.Items.Add(
                $"[{finding.Severity.Label()}] {finding.Title} — {finding.Detail} (confidence {ConfidenceBandInfo.BandFor(finding.Confidence).Label()})");
        }
    }

    private void RefreshDashboard()
    {
        if (_active is null)
        {
            NationalStatusText.Text = "No campaign";
            BriefingSummary.Text = "Create a campaign round to begin.";
            PrioritiesList.Items.Clear();
            return;
        }

        if (_briefing is null)
        {
            NationalStatusText.Text = "Awaiting briefing";
            NationalStatusText.Foreground = (System.Windows.Media.Brush)FindResource("SignalSlate");
            BriefingSummary.Text = $"{_active.Name} · Day {_active.Nation.DayOfGame} · {_active.Provinces.Count} provinces · {_active.Armies.Count} armies";
            PrioritiesList.Items.Clear();
            return;
        }

        NationalStatusText.Text = _briefing.NationalStatus.Label();
        NationalStatusText.Foreground = (System.Windows.Media.Brush)FindResource(_briefing.NationalStatus switch
        {
            OperationalStatus.Sound => "SignalGreen",
            OperationalStatus.Caution => "SignalAmber",
            OperationalStatus.Critical => "SignalRed",
            _ => "SignalSlate",
        });
        BriefingSummary.Text = $"{_briefing.OpenFindings.Count} findings above advisory · evidence {_briefing.Quality.Summary}";
        PrioritiesList.Items.Clear();
        foreach (var line in _briefing.Priorities) PrioritiesList.Items.Add(line);
        CabinetEvidence.Text = $"Evidence: {_briefing.Quality.Summary}";
        RefreshReports();
    }

    // MARK: Orders

    private void RefreshOrderList()
    {
        var selected = (OrdersList.SelectedItem as string);
        OrdersList.Items.Clear();
        foreach (var order in _orders)
        {
            var expired = order.IsExpired() && order.Status == OrderStatus.Pending ? " · EXPIRED" : string.Empty;
            OrdersList.Items.Add(
                $"[{order.Status.Label()}{expired}] {order.Title} — {order.Department.ShortTitle()} · {order.ConfidenceBand.Label()} · {order.EstimatedDuration}");
        }
        if (selected is not null) OrdersList.SelectedItem = selected;
    }

    private Order? SelectedOrder =>
        OrdersList.SelectedIndex >= 0 && OrdersList.SelectedIndex < _orders.Count
            ? _orders[OrdersList.SelectedIndex]
            : null;

    private void OnOrderSelected(object sender, SelectionChangedEventArgs e)
    {
        var order = SelectedOrder;
        if (order is null) return;
        OrderTitle.Text = order.Title;
        OrderDetail.Text =
            $"Objective: {order.Objective}\nDepartment: {order.Department.ToWire()}\nResources: {string.Join(", ", order.RequiredResources.Select(pair => $"{pair.Key.DisplayName()} {pair.Value}"))}\nBenefit: {order.ExpectedBenefit}\nRisk: {order.Risk}\nConfidence: {order.ConfidenceBand.Label()}\nReasoning: {order.Reasoning}\nExpires: {order.ExpiresAt:yyyy-MM-dd HH:mm}\nOutcome: {order.Outcome?.Label() ?? "Not recorded"}";
        OrderSteps.Text = order.GuidedSteps.Count == 0
            ? "No guided steps yet."
            : "Guided steps:\n" + string.Join("\n", order.GuidedSteps.Select((step, i) =>
                $"{i + 1}. [{step.Location}] {step.Instruction} — expect: {step.ExpectedResult}"));
        ModifyBox.Text = order.Objective;
    }

    private async void MutateSelected(Action<Order> change, string confirmation)
    {
        var order = SelectedOrder;
        if (order is null) return;
        change(order);
        if (_active is not null) _store.SaveOrders(_orders, _active.Id);
        RefreshOrderList();
        OrdersList.SelectedIndex = _orders.FindIndex(o => o.Id == order.Id);
        SetStatus(confirmation);
        await Task.CompletedTask;
    }

    private void OnApprove(object sender, RoutedEventArgs e)
    {
        if (_settings.EmergencyStopEngaged)
        {
            SetStatus("Emergency stop is engaged. Release it under Settings to approve orders.");
            return;
        }
        MutateSelected(order =>
        {
            order.Status = OrderStatus.Approved;
            order.DecidedAt = DateTimeOffset.UtcNow;
        }, "Order approved. Follow the guided steps to carry it out.");
    }

    private void OnReject(object sender, RoutedEventArgs e) =>
        MutateSelected(order =>
        {
            order.Status = OrderStatus.Rejected;
            order.DecidedAt = DateTimeOffset.UtcNow;
        }, "Order rejected.");

    private void OnDefer(object sender, RoutedEventArgs e) =>
        MutateSelected(order => order.Status = OrderStatus.AwaitingInformation,
            "Order deferred, awaiting more intelligence.");

    private void OnModifyApprove(object sender, RoutedEventArgs e)
    {
        if (_settings.EmergencyStopEngaged)
        {
            SetStatus("Emergency stop is engaged. Release it under Settings to approve orders.");
            return;
        }
        MutateSelected(order =>
        {
            order.Objective = ModifyBox.Text.Trim().Length > 0 ? ModifyBox.Text.Trim() : order.Objective;
            order.Status = OrderStatus.Approved;
            order.DecidedAt = DateTimeOffset.UtcNow;
        }, "Order modified and approved.");
    }

    private void OnInProgress(object sender, RoutedEventArgs e) =>
        MutateSelected(order => order.Status = OrderStatus.InProgress, "Order marked in progress.");

    private void OnCompleted(object sender, RoutedEventArgs e) =>
        MutateSelected(order =>
        {
            order.Status = OrderStatus.Completed;
            order.CompletedAt = DateTimeOffset.UtcNow;
        }, "Order recorded as completed.");

    private void OnFailed(object sender, RoutedEventArgs e) =>
        MutateSelected(order =>
        {
            order.Status = OrderStatus.Failed;
            order.FailureReason = "Reported failed by the Supreme Commander.";
            order.CompletedAt = DateTimeOffset.UtcNow;
        }, "Order recorded as failed.");

    private void OnOutcomeAchieved(object sender, RoutedEventArgs e) => RecordOutcome(OrderOutcome.Achieved);

    private void OnOutcomeNotAchieved(object sender, RoutedEventArgs e) => RecordOutcome(OrderOutcome.NotAchieved);

    private void OnOutcomeUnknown(object sender, RoutedEventArgs e) => RecordOutcome(OrderOutcome.Unknown);

    /// <summary>
    /// Records the Supreme Commander's judgement of whether an approved or
    /// completed order achieved its expected benefit. The outcome is kept on
    /// the order; nothing else in the campaign is changed, and no observation
    /// is touched.
    /// </summary>
    private void RecordOutcome(OrderOutcome outcome)
    {
        var order = SelectedOrder;
        if (order is null) return;
        if (order.Status is not (OrderStatus.Approved or OrderStatus.Completed))
        {
            SetStatus("An outcome can be recorded on an approved or completed order.");
            return;
        }
        MutateSelected(o => o.Outcome = outcome, outcome switch
        {
            OrderOutcome.Achieved => "Outcome recorded as achieved.",
            OrderOutcome.NotAchieved => "Outcome recorded as not achieved.",
            _ => "Outcome recorded as unknown: the benefit could not be told.",
        });
    }

    private void OnApproveAll(object sender, RoutedEventArgs e)
    {
        if (_settings.EmergencyStopEngaged)
        {
            SetStatus("Emergency stop is engaged.");
            return;
        }
        var now = DateTimeOffset.UtcNow;
        var count = 0;
        foreach (var order in _orders.Where(o => o.Status == OrderStatus.Pending && !o.IsExpired(now)))
        {
            order.Status = OrderStatus.Approved;
            order.DecidedAt = now;
            count++;
        }
        if (_active is not null) _store.SaveOrders(_orders, _active.Id);
        RefreshOrderList();
        SetStatus($"{count} order{(count == 1 ? "" : "s")} approved.");
    }

    private void OnExpireStale(object sender, RoutedEventArgs e)
    {
        var now = DateTimeOffset.UtcNow;
        var changed = false;
        foreach (var order in _orders.Where(o => o.Status == OrderStatus.Pending && o.IsExpired(now)))
        {
            order.Status = OrderStatus.Expired;
            changed = true;
        }
        if (changed && _active is not null) _store.SaveOrders(_orders, _active.Id);
        RefreshOrderList();
        SetStatus(changed ? "Stale orders expired." : "No stale orders.");
    }

    // MARK: Intelligence

    private async void OnCaptureScreen(object sender, RoutedEventArgs e)
    {
        if (_active is null)
        {
            SetStatus("Create or select a campaign first.");
            return;
        }
        if (_session.State != CollectionSession.SessionState.Running) _session.Start(_settings.CaptureTimeoutSeconds);
        RefreshCollection();

        try
        {
            var png = await _capture.CapturePrimaryScreenAsync();
            if (png is null)
            {
                _session.Fail("Screen capture is not available on this display layout.");
                RefreshCollection();
                return;
            }
            await Ingest(png);
        }
        catch (Exception error)
        {
            _session.Fail(error.Message);
        }
        RefreshCollection();
    }

    private async void OnImportScreenshots(object sender, RoutedEventArgs e)
    {
        if (_active is null)
        {
            SetStatus("Create or select a campaign first.");
            return;
        }
        if (_session.State != CollectionSession.SessionState.Running) _session.Start(_settings.CaptureTimeoutSeconds);

        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Import game screenshots",
            Filter = "Images|*.png;*.jpg;*.jpeg|All files|*.*",
            Multiselect = true,
        };
        if (dialog.ShowDialog() != true)
        {
            RefreshCollection();
            return;
        }

        foreach (var file in dialog.FileNames)
        {
            if (_session.State != CollectionSession.SessionState.Running) break;
            try
            {
                var bytes = await File.ReadAllBytesAsync(file);
                await Ingest(bytes);
            }
            catch (Exception error)
            {
                _session.Fail(error.Message);
            }
            RefreshCollection();
        }
        RefreshCollection();
    }

    private async Task Ingest(byte[] png)
    {
        var doctrine = _active?.Nation.Doctrine ?? Doctrine.Allies;
        var result = await _capture.CollectAsync(png, doctrine, _session, UnitCatalogueRegistry.Shared,
            _settings.SimulationIterations);
        if (result is null) return;
        ApplyExtraction(result);
    }

    private void ApplyExtraction(ExtractionResult result)
    {
        var campaign = _active;
        if (campaign is null) return;

        if (result.Economy is { } economy) campaign.Economy = economy;
        if (result.Provinces.Count > 0)
        {
            foreach (var found in result.Provinces)
            {
                campaign.Provinces.RemoveAll(p => string.Equals(p.Name, found.Name, StringComparison.OrdinalIgnoreCase));
                campaign.Provinces.Add(found);
            }
        }
        if (result.Armies.Count > 0) campaign.Armies.AddRange(result.Armies);
        if (result.Production.Count > 0) campaign.Production = result.Production;
        if (result.Intel.Count > 0) campaign.Intel.AddRange(result.Intel);
        if (result.Research.Count > 0)
        {
            foreach (var entry in result.Research)
            {
                campaign.Research.RemoveAll(existing =>
                    string.Equals(existing.Unit, entry.Unit, StringComparison.OrdinalIgnoreCase)
                    && existing.Level == entry.Level);
                campaign.Research.Add(entry);
            }
        }
        if (result.Diplomacy.Count > 0)
        {
            foreach (var entry in result.Diplomacy)
            {
                campaign.Diplomacy.RemoveAll(existing =>
                    string.Equals(existing.Nation, entry.Nation, StringComparison.OrdinalIgnoreCase));
                campaign.Diplomacy.Add(entry);
            }
        }
        if (result.Market.Count > 0)
        {
            foreach (var offer in result.Market)
            {
                campaign.Market.RemoveAll(existing =>
                    existing.Resource == offer.Resource && existing.Direction == offer.Direction
                    && existing.Quantity == offer.Quantity && existing.Price == offer.Price);
                campaign.Market.Add(offer);
            }
        }
        if (result.Panel == PanelKind.MainMap)
            SetStatus("Map frame: nothing recorded — the map carries only decorative labels and marker counts.");
        _store.Save(campaign);
        RefreshDashboard();
    }

    private void OnStopCollection(object sender, RoutedEventArgs e)
    {
        if (_session.State == CollectionSession.SessionState.Running) _session.Stop("Stopped by the Supreme Commander");
        RefreshCollection();
    }

    private void OnClipboardOcr(object sender, RoutedEventArgs e)
    {
        if (!Clipboard.ContainsImage()) { SetStatus("The clipboard has no image."); return; }
        var clipboardImage = Clipboard.GetImage();
        if (clipboardImage is null) return;

        using var memory = new MemoryStream();
        var encoder = new System.Windows.Media.Imaging.PngBitmapEncoder();
        encoder.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(clipboardImage));
        encoder.Save(memory);

        try
        {
            var recognised = _capture.Recognise(memory.ToArray());
            if (recognised.Length == 0) { SetStatus("No text found."); return; }
            var classification = PanelClassifier.Classify(recognised);
            _session.Start(_settings.CaptureTimeoutSeconds);
            var extraction = PanelExtractor.Extract(recognised, classification.Kind,
                _active?.Nation.Doctrine ?? Doctrine.Allies, UnitCatalogueRegistry.Shared);
            ApplyExtraction(extraction);
            SetStatus($"Clipboard read as {classification.Kind}.");
        }
        catch (Exception error)
        {
            SetStatus("Clipboard OCR failed: " + error.Message);
        }
        finally
        {
            if (_session.State == CollectionSession.SessionState.Running) _session.Stop("One-off clipboard read done");
        }
        RefreshCollection();
    }

    private void RefreshCollection()
    {
        if (_session.State == CollectionSession.SessionState.Running)
        {
            var remaining = _session.SecondsRemaining();
            CollectionBanner.Text = $"● RECORDING — stop button above; times out in {Math.Max(0, remaining)}s · frames read {_session.FramesRead} · skipped {_session.FramesSkipped} · records {_session.RecordsCreated}";
        }
        else
        {
            CollectionBanner.Text = "Idle — nothing is being captured.";
        }
        CollectionLog.Text = string.Join("\n", _session.Log.TakeLast(12).Select(entry => entry));
        CaptureHints.Text = string.Join("\n",
            Enum.GetValues<PanelKind>().Select(kind => $"{kind}: {PanelClassifier.CaptureHint(kind)}"));
    }

    // MARK: Combat

    private List<ArmyUnit> _attacker = [];
    private List<ArmyUnit> _defender = [];
    private List<(string Name, Army Army)> _candidates = [];

    private void OnAddAttackerUnit(object sender, RoutedEventArgs e) => AddUnit(_attacker, AttackerUnit, AttackerLevel, AttackerCount, AttackerList, "attacker");
    private void OnAddDefenderUnit(object sender, RoutedEventArgs e) => AddUnit(_defender, DefenderUnit, DefenderLevel, DefenderCount, DefenderList, "defender");

    private void AddUnit(List<ArmyUnit> list, ComboBox unit, TextBox level, TextBox count, ListBox shown, string side)
    {
        if (unit.SelectedItem is not string name) return;
        if (!int.TryParse(level.Text, out var l) || l < 1) { SetStatus($"{side}: level must be a number."); return; }
        if (!int.TryParse(count.Text, out var c) || c < 1) { SetStatus($"{side}: count must be a number."); return; }
        list.Add(new ArmyUnit(name, l, c));
        shown.Items.Add($"{name} L{l} × {c}");
    }

    private void OnClearAttacker(object sender, RoutedEventArgs e) { _attacker.Clear(); AttackerList.Items.Clear(); }
    private void OnClearDefender(object sender, RoutedEventArgs e) { _defender.Clear(); DefenderList.Items.Clear(); }

    private Army BuildSide(string name, List<ArmyUnit> units, ComboBox terrain, CheckBox core, TextBox fort, Doctrine doctrine)
    {
        var terrainChoice = terrain.SelectedIndex switch
        {
            1 => Terrain.Hills,
            2 => Terrain.Mountains,
            3 => Terrain.Forest,
            4 => Terrain.Urban,
            _ => Terrain.Plains,
        };
        double.TryParse(fort.Text, System.Globalization.NumberStyles.Float,
            System.Globalization.CultureInfo.InvariantCulture, out var fortification);
        return new Army(name, doctrine, units.ToList(), terrainChoice, core.IsChecked == true, fortification);
    }

    private void OnSimulate(object sender, RoutedEventArgs e)
    {
        if (_attacker.Count == 0 || _defender.Count == 0)
        {
            SetResult("Add at least one unit to each side.");
            return;
        }
        var doctrine = (Doctrine)Math.Max(0, DoctrineCombo.SelectedIndex);
        var attacker = BuildSide("Attacker", _attacker, AttackerTerrain, AttackerCore, AttackerFort, doctrine);
        var defender = BuildSide("Defender", _defender, DefenderTerrain, DefenderCore, DefenderFort, doctrine);
        var stance = StanceCombo.SelectedIndex switch
        {
            1 => CombatStance.AttackerOnly,
            2 => CombatStance.AirAttack,
            3 => CombatStance.AirPatrol,
            _ => CombatStance.Mutual,
        };
        var iterations = int.TryParse(IterationsBox.Text, out var requested) ? requested : _settings.SimulationIterations;
        var budget = CombatSimulator.IterationBudget(iterations, _settings.RespectThermalState);
        var seed = ulong.TryParse(SeedBox.Text, out var parsedSeed) ? parsedSeed : 0x5EED;

        var result = CombatSimulator.Run(attacker, defender, stance, budget, seed);
        SetResult(
            $"{result.Verdict} — attacker win {result.WinProbability * 100:0.#}% · defender win {result.LossProbability * 100:0.#}% · both destroyed {result.DrawProbability * 100:0.#}%\n" +
            $"{result.Iterations} simulations at seed {seed} · expected survivors {result.ExpectedAttackerSurvivors:0.#} vs {result.ExpectedDefenderSurvivors:0.#} · attacker losses {result.AttackerLossLow:0}–{result.AttackerLossHigh:0}\n" +
            result.CertaintyNote);
    }

    private void SetResult(string text) => SimulationResult.Text = text;

    // MARK: Candidate comparison

    private static string CompositionText(Army army)
    {
        var units = string.Join(", ", army.Units
            .Select(unit => $"{unit.Unit} L{unit.Level} ×{unit.Count}")
            .OrderBy(text => text, StringComparer.Ordinal));
        return units.Length == 0
            ? $"{army.Doctrine.ToWire()} · {army.Terrain.DisplayName()} · no units"
            : $"{army.Doctrine.ToWire()} · {army.Terrain.DisplayName()} · {units}";
    }

    private static bool SameComposition(Army left, Army right) =>
        left.Doctrine == right.Doctrine && left.Terrain == right.Terrain &&
        left.Units.Select(unit => $"{unit.Unit}|{unit.Level}|{unit.Count}|{unit.HealthFraction:0.00}")
            .OrderBy(text => text, StringComparer.Ordinal)
            .SequenceEqual(right.Units
                .Select(unit => $"{unit.Unit}|{unit.Level}|{unit.Count}|{unit.HealthFraction:0.00}")
                .OrderBy(text => text, StringComparer.Ordinal));

    private void OnAddCandidate(object sender, RoutedEventArgs e)
    {
        if (_attacker.Count == 0)
        {
            SetStatus("Add attacker units first.");
            return;
        }
        var doctrine = (Doctrine)Math.Max(0, DoctrineCombo.SelectedIndex);
        var candidate = BuildSide("Attacker", _attacker, AttackerTerrain, AttackerCore, AttackerFort, doctrine);
        if (_candidates.Any(held => SameComposition(held.Army, candidate)))
        {
            SetStatus("That composition is already a candidate.");
            return;
        }
        _candidates.Add(($"Candidate {_candidates.Count + 1}", candidate));
        ComparisonList.Items.Clear();
        ComparisonNote.Text = string.Empty;
        RefreshCandidates();
    }

    private void OnClearCandidates(object sender, RoutedEventArgs e)
    {
        _candidates.Clear();
        ComparisonList.Items.Clear();
        ComparisonNote.Text = string.Empty;
        RefreshCandidates();
    }

    private void RefreshCandidates()
    {
        CandidatesList.Items.Clear();
        foreach (var (name, army) in _candidates)
            CandidatesList.Items.Add($"{name} — {CompositionText(army)}");
    }

    private void OnCompareCandidates(object sender, RoutedEventArgs e)
    {
        if (_candidates.Count < 2 || _defender.Count == 0)
        {
            SetStatus("Hold two or more candidates and a defender, then compare.");
            return;
        }
        var doctrine = (Doctrine)Math.Max(0, DoctrineCombo.SelectedIndex);
        var defender = BuildSide("Defender", _defender, DefenderTerrain, DefenderCore, DefenderFort, doctrine);
        var stance = StanceCombo.SelectedIndex switch
        {
            1 => CombatStance.AttackerOnly,
            2 => CombatStance.AirAttack,
            3 => CombatStance.AirPatrol,
            _ => CombatStance.Mutual,
        };
        var iterations = int.TryParse(IterationsBox.Text, out var requested) ? requested : _settings.SimulationIterations;
        var budget = CombatSimulator.IterationBudget(iterations, _settings.RespectThermalState);

        var ranked = CombatSimulator.CompareCompositions(
            _candidates.Select(held => held.Army).ToList(),
            defender, stance, budget, CombatSimulator.ComparisonSeed);

        ComparisonList.Items.Clear();
        for (var index = 0; index < ranked.Count; index++)
        {
            var entry = ranked[index];
            var name = _candidates
                .Where(held => SameComposition(held.Army, entry.Army))
                .Select(held => held.Name)
                .FirstOrDefault() ?? $"Candidate {index + 1}";
            ComparisonList.Items.Add(
                $"#{index + 1} · {name} — win {entry.Result.WinProbability * 100:0.#}% · losses {entry.Result.AttackerLossLow:0}–{entry.Result.AttackerLossHigh:0} units · surviving {entry.Result.ExpectedAttackerSurvivors:0.#} units · {CompositionText(entry.Army)}");
        }
        ComparisonNote.Text =
            $"{budget} simulations per candidate, each at seed {CombatSimulator.ComparisonSeed}. Compare again to reproduce every figure exactly." +
            (budget < _settings.SimulationIterations ? " The computer is under load, so the odds are coarser than usual." : string.Empty);
    }

    // MARK: Campaigns, reports, LAN

    private void OnExportCampaign(object sender, RoutedEventArgs e)
    {
        if (_active is null) return;
        var dialog = new Microsoft.Win32.SaveFileDialog
        {
            FileName = $"{_active.Name}.warcabinet.json",
            Filter = "War Cabinet interchange|*.json",
        };
        if (dialog.ShowDialog() != true) return;
        File.WriteAllText(dialog.FileName, _store.ExportDocument(_active, _orders));
        SetStatus($"Exported {_active.Name}.");
    }

    private void OnImportCampaign(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = "War Cabinet interchange|*.json",
        };
        if (dialog.ShowDialog() != true) return;
        try
        {
            var document = _store.ImportDocument(File.ReadAllText(dialog.FileName));
            var campaign = document.Campaign;
            if (_campaigns.Any(c => c.Id == campaign.Id))
            {
                campaign.Id = Guid.NewGuid();
                campaign.Name += " (imported)";
            }
            campaign.UpdatedAt = DateTimeOffset.UtcNow;
            _campaigns.Insert(0, campaign);
            foreach (var order in document.Orders) order.CampaignId = campaign.Id;
            _store.Save(campaign);
            _store.SaveOrders(document.Orders, campaign.Id);
            RefreshCampaigns();
            SelectCampaign(campaign);
            SetStatus($"Imported {campaign.Name}.");
        }
        catch (Exception error)
        {
            SetStatus("Import failed: " + error.Message);
        }
    }

    private void OnStartLanShare(object sender, RoutedEventArgs e)
    {
        if (_active is null) return;
        _lanShare ??= new LanShare();
        var url = _lanShare.Share(_store.ExportDocument(_active, _orders), _active.Name);
        SetStatus($"Sharing on the local network: {url} (open it from the iPhone's browser to import).");
    }

    private void OnStopLanShare(object sender, RoutedEventArgs e)
    {
        _lanShare?.Dispose();
        _lanShare = null;
        SetStatus("Local network sharing stopped.");
    }

    // MARK: Settings and diagnostics

    private void RefreshSettings()
    {
        EmergencyStopBox.IsChecked = _settings.EmergencyStopEngaged;
        ExpiryBox.Text = _settings.OrderExpiryMinutes.ToString();
        SimIterationsBox.Text = _settings.SimulationIterations.ToString();
    }

    private void OnSaveSettings(object sender, RoutedEventArgs e)
    {
        if (int.TryParse(ExpiryBox.Text, out var expiry) && expiry > 0) _settings.OrderExpiryMinutes = expiry;
        if (int.TryParse(SimIterationsBox.Text, out var iterations) && iterations >= 100)
            _settings.SimulationIterations = iterations;
        _store.Save(_settings);
        SetStatus("Settings saved.");
    }

    private void OnEmergencyStopToggled(object sender, RoutedEventArgs e)
    {
        _settings.EmergencyStopEngaged = EmergencyStopBox.IsChecked == true;
        _store.Save(_settings);
        SetStatus(_settings.EmergencyStopEngaged
            ? "Emergency stop engaged. The cabinet can advise but not propose."
            : "Emergency stop released.");
    }

    /// <summary>
    /// The round at a glance, as text: decisions taken, department accuracy,
    /// open orders, provinces needing attention and the latest briefing.
    /// Read-only — built only from what the campaign store already holds.
    /// </summary>
    private static string DigestSummary(CampaignDigest digest)
    {
        var lines = new List<string>
        {
            $"Approved {digest.Approved} · rejected {digest.Rejected} · failed {digest.Failed}",
        };

        lines.Add(digest.Departments.Count == 0
            ? "Department accuracy: no decisions on file."
            : "Department accuracy: " + string.Join(" · ", digest.Departments.Select(entry =>
                $"{entry.Department.ShortTitle()} {Math.Round(entry.Accuracy * 100):0}% ({entry.Approved}/{entry.Total})")));

        lines.Add(digest.OpenOrders.Count == 0
            ? "Open orders: none."
            : $"Open orders ({digest.OpenOrders.Count}): " + string.Join(" · ", digest.OpenOrders.Select(order =>
                $"[{order.Status.Label()}] {order.Title}")));

        lines.Add(digest.ProvincesNeedingAttention.Count == 0
            ? "Provinces needing attention: none below the morale watch line."
            : "Provinces needing attention: " + string.Join(", ", digest.ProvincesNeedingAttention.Select(province =>
                $"{province.Name} {province.Morale:0}%")));

        lines.Add(digest.Briefing is { } briefing
            ? $"Latest briefing: {briefing.NationalStatus.Label()}, {briefing.Findings.Count} findings, {briefing.OpenFindings.Count} above advisory"
            : "Latest briefing: the cabinet has not met.");

        lines.Add("Last collection " + (digest.LastCollection is { } collection
            ? $"{collection:yyyy-MM-dd HH:mm}"
            : "none on file") + " · last briefing " + (digest.LastBriefing is { } briefingAt
            ? $"{briefingAt:yyyy-MM-dd HH:mm}"
            : "none"));

        return string.Join("\n", lines);
    }

    private void RefreshReports()
    {
        CampaignReport.Text = _active is null ? string.Empty :
            $"{_active.Name} · Day {_active.Nation.DayOfGame} · {_active.Nation.Doctrine.ToWire()}\n" +
            $"Provinces {_active.Provinces.Count} (owned {_active.OwnedProvinces.Count()}, critical morale {_active.CriticalProvinces.Count}) · armies {_active.Armies.Count} · intel {_active.Intel.Count}\n" +
            $"Average morale {( _active.AverageMorale is { } morale ? $"{morale:0}%" : "unknown")} · objectives {_active.Objectives.Count}";

        DigestText.Text = _active is null
            ? string.Empty
            : DigestSummary(CampaignDigest.Build(_active, _orders, _briefing));

        TimelineList.Items.Clear();
        if (_active is not null)
        {
            foreach (var province in _active.Provinces.OrderBy(p => p.ObservedAt))
                TimelineList.Items.Add($"{province.ObservedAt:yyyy-MM-dd HH:mm} — {province.Name}: morale {province.Morale:0}%, {province.Terrain.DisplayName()}, {province.Provenance.Label()}");
            foreach (var army in _active.Armies.OrderBy(a => a.ObservedAt))
                TimelineList.Items.Add($"{army.ObservedAt:yyyy-MM-dd HH:mm} — {army.Name}: {army.TotalUnits} units, {army.Terrain.DisplayName()}, {army.Provenance.Label()}");
        }

        ReportsList.Items.Clear();
        if (_briefing is not null)
        {
            foreach (var finding in _briefing.Findings)
                ReportsList.Items.Add($"[{finding.Department.ShortTitle()}] [{finding.Severity.Label()}] {finding.Title} — {finding.Detail}");
        }
        if (_active is not null)
        {
            foreach (var report in _active.Intel)
                ReportsList.Items.Add($"[INTEL] {report.Subject}: {report.Summary} ({(report.IsConfirmed ? "confirmed" : "inferred")})");
        }

        // Recorded outcomes are the Supreme Commander's own judgement, not
        // observations; they are shown in the report against the order they
        // were recorded on.
        foreach (var order in _orders)
        {
            if (order.Outcome is { } outcome)
                ReportsList.Items.Add(
                    $"[ORDER] {order.Title} — {order.Status.Label()}, outcome {outcome.Label()}");
        }
    }

    private void OnRunDiagnostics(object sender, RoutedEventArgs e)
    {
        var catalogue = UnitCatalogueRegistry.Shared;
        var resolved = 0;
        foreach (var unit in catalogue.UnitNames)
            foreach (var level in catalogue.DescribedLevels(unit))
                foreach (var doctrine in Enum.GetValues<Doctrine>())
                    if (catalogue.Resolve(unit, level, doctrine) is CatalogueLookup.Found) resolved++;

        DiagnosticsText.Text =
            $"Catalogue: {catalogue.Records.Count} records · {catalogue.UnitNames.Count} unit types · {resolved} resolved combinations\n" +
            $"Campaigns: {_campaigns.Count} · active orders: {_orders.Count} · store: {_store.Root}\n" +
            $"Engine rules version: {CombatEngine.RulesVersion} · .NET {Environment.Version}\n" +
            $"Process memory: {Process.GetCurrentProcess().WorkingSet64 / (1024 * 1024)} MB · thermal preference: {_settings.RespectThermalState}";
        SetStatus("Diagnostics complete.");
    }

    private void OnTabChanged(object sender, SelectionChangedEventArgs e)
    {
        if (Tabs.SelectedIndex == 3) RefreshCollection();
        if (Tabs.SelectedIndex == 4) SetResult(SimulationResult.Text);
        if (Tabs.SelectedIndex == 5) RefreshReports();
        if (Tabs.SelectedIndex == 6) RefreshSettings();
    }

    private void SetStatus(string message) => StatusStrip.Text = message;
}
