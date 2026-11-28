#!/bin/bash

# ==========================================
# Ultimate Recon v3.0 - Reporting Module
# Generates Professional Interactive HTML Reports
# ==========================================

generate_html_report() {
    local domain="$1"
    local output_dir="$2"
    local report_file="${output_dir}/report.html"
    local assets_file="${output_dir}/assets.jsonl"
    local scan_date=$(date '+%Y-%m-%d %H:%M:%S')
    
    log_info "Generating interactive HTML report..."
    
    # 1. Read Data
    local total_assets=0
    local live_hosts=0
    local vulns=0
    
    if [[ -f "$assets_file" ]]; then
        total_assets=$(wc -l < "$assets_file")
    fi
     if [[ -f "${output_dir}/subdomains/live.txt" ]]; then
        live_hosts=$(wc -l < "${output_dir}/subdomains/live.txt")
    fi
    if [[ -f "${output_dir}/nuclei/results.txt" ]]; then
        vulns=$(wc -l < "${output_dir}/nuclei/results.txt")
    fi
    
    # 2. Escape JSON for JS embedding
    # We read the file content and escape backslashes and double quotes
    local json_data="[]"
    if [[ -f "$assets_file" ]]; then
        # Convert JSONL to JSON Array. 
        # Note: If jsonl is large, this might be slow. V3.0 is fast, so manageable.
        if command -v jq &>/dev/null; then
            json_data=$(jq -s '.' "$assets_file")
        else
            log_warning "jq not found available for report generation. Report will be empty."
        fi
    fi
    
    # 3. Generate HTML
    cat > "$report_file" <<EOF
<!DOCTYPE html>
<html lang="en" data-bs-theme="dark">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Ultimate Recon Report - ${domain}</title>
    
    <!-- CSS Dependencies (CDN) -->
    <link href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/css/bootstrap.min.css" rel="stylesheet">
    <link href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css" rel="stylesheet">
    <link href="https://cdn.datatables.net/1.13.4/css/dataTables.bootstrap5.min.css" rel="stylesheet">
    
    <style>
        :root {
            --brand-primary: #00d2ff;
            --brand-secondary: #3a7bd5;
            --bg-dark: #0f172a;
            --card-bg: #1e293b;
        }
        
        body {
            background-color: var(--bg-dark);
            font-family: 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;
            color: #e2e8f0;
        }
        
        .navbar {
            background: rgba(15, 23, 42, 0.95);
            backdrop-filter: blur(10px);
            border-bottom: 1px solid rgba(255,255,255,0.1);
        }
        
        .brand-text {
            background: linear-gradient(45deg, var(--brand-primary), var(--brand-secondary));
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
            font-weight: 800;
        }
        
        .stat-card {
            background: var(--card-bg);
            border: 1px solid rgba(255,255,255,0.05);
            border-radius: 12px;
            transition: transform 0.2s;
        }
        
        .stat-card:hover {
            transform: translateY(-5px);
            box-shadow: 0 10px 20px rgba(0,0,0,0.2);
        }
        
        .icon-box {
            width: 48px;
            height: 48px;
            border-radius: 10px;
            display: flex;
            align-items: center;
            justify-content: center;
            font-size: 1.5rem;
        }
        
        .chart-container {
            position: relative;
            height: 300px;
        }

        .badge {
            font-weight: 500;
            letter-spacing: 0.5px;
        }
        
        table.dataTable tbody tr {
            background-color: transparent !important;
        }
        
        .dataTables_wrapper .dataTables_length, .dataTables_wrapper .dataTables_filter, .dataTables_wrapper .dataTables_info, .dataTables_wrapper .dataTables_processing, .dataTables_wrapper .dataTables_paginate {
            color: #94a3b8 !important;
        }
        
        .page-item.active .page-link {
            background-color: var(--brand-secondary);
            border-color: var(--brand-secondary);
        }
        
        .page-link {
            background-color: var(--card-bg);
            border-color: rgba(255,255,255,0.1);
            color: #94a3b8;
        }
    </style>
</head>
<body>

    <!-- Navbar -->
    <nav class="navbar navbar-expand-lg fixed-top">
        <div class="container-fluid">
            <a class="navbar-brand" href="#">
                <i class="fas fa-bolt text-info me-2"></i>
                <span class="brand-text">ULTIMATE RECON v3.0</span>
            </a>
            <div class="d-flex align-items-center">
                <span class="badge bg-secondary me-3"><i class="far fa-clock me-1"></i> ${scan_date}</span>
                <span class="badge bg-primary"><i class="fas fa-bullseye me-1"></i> ${domain}</span>
            </div>
        </div>
    </nav>

    <!-- Main Content -->
    <div class="container-fluid mt-5 pt-4 px-4">
        
        <!-- Dashboard Header -->
        <div class="row mb-4 mt-3 animate__animated animate__fadeIn">
            <!-- Stat 1: Total Assets -->
            <div class="col-md-3">
                <div class="stat-card p-3 d-flex align-items-center">
                    <div class="icon-box bg-primary bg-opacity-25 text-primary me-3">
                        <i class="fas fa-database"></i>
                    </div>
                    <div>
                        <h6 class="text-muted mb-0">Total Assets</h6>
                        <h3 class="text-white mb-0" id="stat-total">0</h3>
                    </div>
                </div>
            </div>
            
            <!-- Stat 2: Live Hosts -->
            <div class="col-md-3">
                <div class="stat-card p-3 d-flex align-items-center">
                    <div class="icon-box bg-success bg-opacity-25 text-success me-3">
                        <i class="fas fa-server"></i>
                    </div>
                    <div>
                        <h6 class="text-muted mb-0">Live Hosts</h6>
                        <h3 class="text-white mb-0" id="stat-live">0</h3>
                    </div>
                </div>
            </div>
            
            <!-- Stat 3: Vulnerabilities -->
            <div class="col-md-3">
                <div class="stat-card p-3 d-flex align-items-center">
                    <div class="icon-box bg-danger bg-opacity-25 text-danger me-3">
                        <i class="fas fa-bug"></i>
                    </div>
                    <div>
                        <h6 class="text-muted mb-0">Vulnerabilities</h6>
                        <h3 class="text-white mb-0" id="stat-vulns">0</h3>
                    </div>
                </div>
            </div>
            
            <!-- Stat 4: JavaScript Files -->
            <div class="col-md-3">
                <div class="stat-card p-3 d-flex align-items-center">
                    <div class="icon-box bg-warning bg-opacity-25 text-warning me-3">
                        <i class="fab fa-js"></i>
                    </div>
                    <div>
                        <h6 class="text-muted mb-0">JS Files</h6>
                        <h3 class="text-white mb-0" id="stat-js">0</h3>
                    </div>
                </div>
            </div>
        </div>

        <!-- Charts Row -->
        <div class="row mb-4">
            <!-- Tech Stack Chart -->
            <div class="col-md-6 mb-3">
                <div class="card stat-card h-100">
                    <div class="card-header bg-transparent border-0">
                        <h5 class="card-title text-white mb-0"><i class="fas fa-layer-group me-2"></i>Top Technologies</h5>
                    </div>
                    <div class="card-body">
                        <div class="chart-container">
                            <canvas id="techChart"></canvas>
                        </div>
                    </div>
                </div>
            </div>
            
            <!-- Asset Types Chart -->
            <div class="col-md-6 mb-3">
                <div class="card stat-card h-100">
                    <div class="card-header bg-transparent border-0">
                        <h5 class="card-title text-white mb-0"><i class="fas fa-chart-pie me-2"></i>Asset Distribution</h5>
                    </div>
                    <div class="card-body">
                        <div class="chart-container">
                            <canvas id="typeChart"></canvas>
                        </div>
                    </div>
                </div>
            </div>
        </div>

        <!-- Data Table -->
        <div class="row">
            <div class="col-12">
                <div class="card stat-card">
                    <div class="card-header bg-transparent border-0 d-flex justify-content-between align-items-center">
                        <h5 class="card-title text-white mb-0"><i class="fas fa-table me-2"></i>Asset Inventory</h5>
                        <div class="btn-group">
                            <button class="btn btn-sm btn-outline-info" onclick="filterData('all')">All</button>
                            <button class="btn btn-sm btn-outline-success" onclick="filterData('live')">Live Only</button>
                            <button class="btn btn-sm btn-outline-danger" onclick="filterData('critical')">High Value</button>
                        </div>
                    </div>
                    <div class="card-body">
                        <div class="table-responsive">
                            <table id="assetsTable" class="table table-hover table-dark w-100 align-middle">
                                <thead>
                                    <tr>
                                        <th>Asset / URL</th>
                                        <th>Type</th>
                                        <th>Status</th>
                                        <th>Title</th>
                                        <th>Tech & Tags</th>
                                        <th>Score</th>
                                    </tr>
                                </thead>
                                <tbody>
                                    <!-- Populated by JS -->
                                </tbody>
                            </table>
                        </div>
                    </div>
                </div>
            </div>
        </div>
        
        <footer class="text-center py-4 text-muted small">
            Generated by Ultimate Recon Framework v3.0
        </footer>

    </div>

    <!-- Scripts -->
    <script src="https://code.jquery.com/jquery-3.6.0.min.js"></script>
    <script src="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/js/bootstrap.bundle.min.js"></script>
    <script src="https://cdn.jsdelivr.net/npm/chart.js"></script>
    <script src="https://cdn.datatables.net/1.13.4/js/jquery.dataTables.min.js"></script>
    <script src="https://cdn.datatables.net/1.13.4/js/dataTables.bootstrap5.min.js"></script>

    <script>
        // Embed Data passed from Bash
        const rawData = ${json_data};
        let table; // Global table instance
        
        $(document).ready(function() {
            // 1. Process Data
            let totalAssets = rawData.length;
            let live = rawData.filter(x => x.http_status && x.http_status > 0).length;
            let jsFiles = rawData.filter(x => x.asset_type === 'js-discovery').length;
            
            // Update Stats
            $('#stat-total').text(totalAssets);
            $('#stat-live').text(live);
            $('#stat-js').text(jsFiles);
            $('#stat-vulns').text("${vulns}");

            // 2. Prepare Chart Data
            const techCounts = {};
            const typeCounts = {};

            rawData.forEach(item => {
                // Tech
                if (item.tech_stack && Array.isArray(item.tech_stack)) {
                    item.tech_stack.forEach(t => {
                        techCounts[t] = (techCounts[t] || 0) + 1;
                    });
                }
                
                // Type
                const type = item.asset_type || 'unknown';
                typeCounts[type] = (typeCounts[type] || 0) + 1;
            });

            // 3. Render Tech Chart (Top 10)
            const sortedTech = Object.entries(techCounts).sort((a,b) => b[1] - a[1]).slice(0, 10);
            new Chart(document.getElementById('techChart'), {
                type: 'bar',
                data: {
                    labels: sortedTech.map(x => x[0]),
                    datasets: [{
                        label: 'Count',
                        data: sortedTech.map(x => x[1]),
                        backgroundColor: 'rgba(58, 123, 213, 0.7)',
                        borderColor: '#3a7bd5',
                        borderWidth: 1,
                        borderRadius: 5
                    }]
                },
                options: {
                    responsive: true,
                    maintainAspectRatio: false,
                    plugins: { legend: { display: false } },
                    scales: { 
                        y: { 
                            grid: { color: 'rgba(255,255,255,0.05)' },
                            ticks: { color: '#94a3b8' }
                        },
                        x: { 
                            grid: { display: false },
                            ticks: { color: '#94a3b8' }
                        }
                    }
                }
            });

            // 4. Render Type Chart
            new Chart(document.getElementById('typeChart'), {
                type: 'doughnut',
                data: {
                    labels: Object.keys(typeCounts),
                    datasets: [{
                        data: Object.values(typeCounts),
                        backgroundColor: [
                            '#00d2ff', '#3a7bd5', '#f53844', '#f9db5c', '#9b59b6', '#2ecc71', '#e74c3c', '#3498db'
                        ],
                        borderWidth: 0,
                        hoverOffset: 10
                    }]
                },
                options: {
                    responsive: true,
                    maintainAspectRatio: false,
                    plugins: { 
                        legend: { 
                            position: 'right', 
                            labels: { color: '#94a3b8', usePointStyle: true } 
                        } 
                    },
                    cutout: '70%'
                }
            });

            // 5. Initialize DataTable
            table = $('#assetsTable').DataTable({
                data: rawData,
                columns: [
                    { 
                        data: 'url',
                        render: function(data, type, row) {
                            if (!data) return '-';
                            let displayUrl = data.length > 50 ? data.substring(0, 47) + '...' : data;
                            return \`<a href="\${data}" target="_blank" class="text-info text-decoration-none fw-bold" title="\${data}">
                                <i class="fas fa-external-link-alt small me-1"></i> \${displayUrl}
                            </a>\`;
                        }
                    },
                    { 
                        data: 'asset_type',
                        render: function(data) {
                            let badgeClass = 'bg-secondary';
                            if (data === 'api') badgeClass = 'bg-primary';
                            if (data === 'admin') badgeClass = 'bg-danger';
                            if (data === 'live') badgeClass = 'bg-success';
                            if (data === 'js-discovery') badgeClass = 'bg-warning text-dark';
                            return \`<span class="badge \${badgeClass} rounded-pill">\${data}</span>\`;
                        }
                    },
                    { 
                        data: 'http_status',
                        render: function(data) {
                            if (!data || data === 0) return '<span class="text-muted small">-</span>';
                            let color = 'text-success';
                            if (data >= 300 && data < 400) color = 'text-info';
                            if (data >= 400 && data < 500) color = 'text-warning';
                            if (data >= 500) color = 'text-danger';
                            return \`<span class="fw-bold \${color}">\${data}</span>\`;
                        }
                    },
                    { 
                        data: 'title', 
                        defaultContent: '<span class="text-muted small italic">No Title</span>',
                        render: function(data) {
                            if (!data) return '<span class="text-muted small italic">No Title</span>';
                            return data.length > 30 ? data.substring(0, 30) + '...' : data;
                        }
                    },
                    { 
                        data: 'tech_stack',
                        render: function(data) {
                            if (!data || data.length === 0) return '-';
                            return data.map(t => \`<span class="badge bg-dark border border-secondary text-light me-1 mb-1">\${t}</span>\`).join('');
                        }
                    },
                    { 
                        data: 'score',
                        render: function(data) {
                            if (!data) return '-';
                            let color = 'bg-secondary';
                            if (data > 80) color = 'bg-danger';
                            else if (data > 50) color = 'bg-warning text-dark';
                            else if (data > 20) color = 'bg-info text-dark';
                            
                            return \`<div class="d-flex align-items-center">
                                <div class="progress flex-grow-1 me-2" style="height: 6px; background-color: rgba(255,255,255,0.1);">
                                    <div class="progress-bar \${color}" role="progressbar" style="width: \${data}%"></div>
                                </div>
                                <small class="text-muted">\${data}</small>
                            </div>\`;
                        }
                    }
                ],
                order: [[5, 'desc']], // Sort by Score default
                pageLength: 15,
                language: {
                    search: "",
                    searchPlaceholder: "Search assets..."
                },
                dom: '<"d-flex justify-content-between mb-3"f>rt<"d-flex justify-content-between mt-3"ip>',
                createdRow: function(row, data, dataIndex) {
                    // Add subtle glow to high value targets
                    if (data.score > 80) {
                        \$(row).addClass('border-start border-3 border-danger');
                    }
                }
            });
        });
        
        // Custom Filter Logic
        function filterData(mode) {
            $.fn.dataTable.ext.search.pop(); // Clear previous filters
            
            if (mode === 'live') {
                $.fn.dataTable.ext.search.push(function(settings, data, dataIndex) {
                    const status = parseFloat(data[2]) || 0; // status column index 2
                    return status > 0; 
                });
            } else if (mode === 'critical') {
                 $.fn.dataTable.ext.search.push(function(settings, data, dataIndex) {
                    const htmlScore = data[5]; // Score column
                    // Parse text from the html
                     const score = parseFloat($(htmlScore).text()) || 0; 
                    return score > 60; 
                });
            }
            
            table.draw();
        }

    </script>
</body>
</html>
EOF
    
    log_success "Report generated: $report_file"
}

export -f generate_html_report
