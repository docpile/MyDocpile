<?php
/**
 * MODULE: Dynamic JS - Admin Mode
 */
if (basename($_SERVER['PHP_SELF']) == basename(__FILE__)) die('Direct access not permitted');

$currentUser = $_SESSION['username'] ?? '';
global $user_details, $cloud_admin_mode_cloudlist, $cloud_enable_admin_mode;
$adminKeys = [];
$adminNonces = [];
if (!empty($user_details) && is_array($user_details)) {
    foreach ($user_details as $ud) {
        if (isset($ud['name']) && $ud['name'] === $currentUser && !empty($ud['cloud']) && is_array($ud['cloud'])) {
            foreach ($ud['cloud'] as $k => $c) {
                if (isset($c['rights']) && $c['rights'] === 'admin_mode') {
                    $adminKeys[] = $k;
                    $adminNonces[$k] = $_SESSION['admin_nonce'][$k] ?? '';
                }
            }
        }
    }
}

$ceCloudlistEnabled = false;
$ceCloudlistNonce = '';
if (
    !empty($adminKeys) &&
    !empty($cloud_enable_admin_mode) &&
    empty($_SESSION['ssh_clouds_disabled']) &&
    empty($_SESSION['hibp_breached']) &&
    function_exists('getUserRole') &&
    strtolower((string)getUserRole($currentUser)) === 'admin' &&
    !empty($cloud_admin_mode_cloudlist)
) {
    require_once __DIR__ . '/modules.stfp_admin_mode.server.php';
    $clCheck = AdminModeServer::validateCloudlistPath($cloud_admin_mode_cloudlist);
    if (!empty($clCheck['valid'])) {
        $ceCloudlistEnabled = true;
        if (session_status() === PHP_SESSION_NONE) @session_start();
        if (empty($_SESSION['admin_cloudlist_nonce'])) {
            $_SESSION['admin_cloudlist_nonce'] = bin2hex(random_bytes(32));
        }
        $ceCloudlistNonce = $_SESSION['admin_cloudlist_nonce'];
    }
}

if (!empty($adminKeys)):
?>
// EXPLICIT PHP INJECTION: JS perfectly knows which tabs are Admin tabs
const ceAdminKeys = <?php echo json_encode(array_values(array_unique($adminKeys))); ?>;
const ceAdminInitNonces = <?php echo json_encode($adminNonces); ?>;
window.ceCloudlistEnabled = <?php echo $ceCloudlistEnabled ? 'true' : 'false'; ?>;
window.ceCloudlistNonce = <?php echo json_encode($ceCloudlistNonce); ?>;

let _ceAdminLastTab = null;
let _ceAdminIsChecking = false;
window.myCloudAdminNonce = '';
window.myCloudAdminNonces = Object.assign({}, ceAdminInitNonces || {});
window.myCloudGetAdminNonce = function(cloudKey) {
    const k = cloudKey || (typeof myCloudState !== 'undefined' ? myCloudState.key : '');
    return (k && window.myCloudAdminNonces[k]) || window.myCloudAdminNonce || '';
};
window.myCloudSetAdminNonce = function(cloudKey, nonce) {
    if (!nonce) return;
    if (cloudKey) window.myCloudAdminNonces[cloudKey] = nonce;
    if (typeof myCloudState === 'undefined' || !cloudKey || myCloudState.key === cloudKey) {
        window.myCloudAdminNonce = nonce;
    }
};


function ceEscHtml(str) {
    return String(str ?? '').replace(/[&<>"']/g, function(m) {
        return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m];
    });
}

// SMART SESSION: Keep alive while user is active on screen
let _ceAdminLastActivity = Date.now();
['mousedown', 'keydown', 'touchstart', 'mousemove'].forEach(ev => {
    window.addEventListener(ev, () => { _ceAdminLastActivity = Date.now(); }, {passive: true});
});

setInterval(() => {
    if (typeof myCloudState !== 'undefined' && ceAdminKeys.includes(myCloudState.key) && (Date.now() - _ceAdminLastActivity < 60000)) {
        const hbKey = myCloudState.key;
        const fd = new URLSearchParams();
        fd.append('myCloud_action', 'admin_heartbeat');
        fd.append('myCloud_key', hbKey);
        if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
        fetch('', {method: 'POST', body: fd}).then(r => r.json()).then(res => {
            if (res.admin_nonce) window.myCloudSetAdminNonce(hbKey, res.admin_nonce);
        }).catch(() => {});
    }
}, 300000); // Pulse every 5 minutes if active

// PASSIVE OBSERVER
setInterval(() => {
    if (typeof myCloudState === 'undefined' || !myCloudState.key || _ceAdminIsChecking || myCloudState.isInitializing) return;
    
    // Check if the current tab is an admin tab using the hardcoded PHP array
    if (ceAdminKeys.includes(myCloudState.key)) {
        if (_ceAdminLastTab !== myCloudState.key) {
            _ceAdminIsChecking = true;
            const checkedKey = myCloudState.key;
            _ceAdminLastTab = checkedKey;
            
            const fd = new URLSearchParams();
            fd.append('myCloud_action', 'admin_check');
            fd.append('myCloud_key', checkedKey);
            if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
            
            // Bypass our own interceptor for the status check
            (window._origFetch || window.fetch)('', {method: 'POST', body: fd}).then(r=>r.json()).then(res => {
                _ceAdminIsChecking = false;
                if (myCloudState.key !== checkedKey) return;
                const targetDir = myCloudState.currentDir || '/';
                const loadAdminDir = () => {
                    if (typeof myCloudExpandToPath === 'function') myCloudExpandToPath(targetDir);
                    if (typeof myCloudFetchDirectory === 'function') {
                        myCloudFetchDirectory(targetDir, 1, false, targetDir !== '/' ? { include_ancestors: '1' } : {});
                    }
                };
                if (res.status !== 'OK') {
                    myCloudPromptAdminAuth(() => {
                        loadAdminDir();
                    });
                } else {
                    window.myCloudAdminNonce = res.admin_nonce || '';
                    window.myCloudSetAdminNonce(checkedKey, res.admin_nonce || '');
                    if (!myCloudState.loadedDirs.includes(targetDir)) {
                        loadAdminDir();
                    }
                }
            }).catch(() => { _ceAdminIsChecking = false; });
        }
    } else {
        _ceAdminLastTab = null;
    }
}, 500);

// NATIVE API INTERCEPT: Append Nonce to write requests safely by globally hooking fetch
if (typeof window._origFetch === 'undefined') {
    window._origFetch = window.fetch;
    window.fetch = function() {
        if (arguments[1] && arguments[1].body) {
            const body = arguments[1].body;
            let isReq = false;
            let reqCloudKey = '';
            
            if (body instanceof URLSearchParams) {
                 if (body.has('myCloud_key') && ceAdminKeys.includes(body.get('myCloud_key'))) {
                    reqCloudKey = body.get('myCloud_key');
                    const activeNonce = window.myCloudGetAdminNonce(reqCloudKey);
                    if (!body.has('admin_nonce')) body.append('admin_nonce', activeNonce);
                     isReq = true;
                 }
             } else if (body instanceof FormData) {
                 if (body.has('myCloud_key') && ceAdminKeys.includes(body.get('myCloud_key'))) {
                    reqCloudKey = body.get('myCloud_key');
                    const activeNonce = window.myCloudGetAdminNonce(reqCloudKey);
                    if (!body.has('admin_nonce')) body.append('admin_nonce', activeNonce);
                     isReq = true;
                 }
             }
            
            if (isReq) {
                return window._origFetch.apply(this, arguments).then(async res => {
                    const cType = (res.headers && res.headers.get('content-type')) || '';
                    if (cType.includes('application/json')) {
                        const clonedRes = res.clone();
                        try {
                            const data = await clonedRes.json();
                            if (data && data.admin_nonce) {
                                window.myCloudSetAdminNonce(reqCloudKey, data.admin_nonce);
                            }
                        } catch(e) {}
                    }
                    return res;
                });
            }
        }
        return window._origFetch.apply(this, arguments);
    };
}

// STANDALONE MODAL
function myCloudPromptAdminAuth(onSuccess) {
    const L = typeof myCloud_LANG !== 'undefined' ? myCloud_LANG : {};
    const overlay = document.getElementById('myCloudModalOverlay');
    const modal = document.getElementById('myCloudModal');
    if (!overlay || !modal) return;

    if (typeof myCloudResetModal === 'function') myCloudResetModal();
    
    overlay.style.display = 'flex';
    overlay.style.zIndex = '16000'; 
    modal.className = 'myCloudModal'; 
    
    // HONEYPOT: Hidden from user, visible to browser heuristics.
    const honeypotHtml = 
        '<div style="position:absolute; left:-9999px; top:-9999px; opacity:0; height:0; width:0; overflow:hidden;" aria-hidden="true">' +
            '<input type="text" name="fake_username_honeypot" autocomplete="username" tabindex="-1">' +
            '<input type="password" name="fake_password_honeypot" autocomplete="current-password" tabindex="-1">' +
        '</div>';

    modal.innerHTML = 
        '<div class="myCloudModalHeader" style="background:#e81123; color:#fff;">' + ceEscHtml(L.am_auth_title || 'Server Administration') + '</div>' +
        '<div class="myCloudModalBody" style="padding: 24px;">' +
            '<div style="margin-bottom:15px; font-size:14px; color:#333;">' + ceEscHtml(L.am_auth_desc || 'Enter SSH password for this server.') + '</div>' +
            '<div id="ceAdminPwdContainer" style="position:relative; width:100%;">' +
                honeypotHtml +
                '<input type="password" id="ceAdminPwdInput" class="myCloudInlineInput" placeholder="' + ceEscHtml(L.am_auth_pwd_ph || 'Password...') + '" ' +
                    'autocomplete="new-password one-time-code" spellcheck="false" autocorrect="off" autocapitalize="off" data-lpignore="true" ' +
                    'style="width:100%; box-sizing:border-box; padding:10px; padding-right:40px; margin-bottom:10px; border-radius:4px; font-size:16px;">' +
                '<div id="ceAdminToggleVis" style="position:absolute; right:10px; top:10px; cursor:pointer; opacity:0.5; user-select:none;" title="Show/Hide">' +
                    '<svg viewBox="0 0 24 24" width="20" height="20" fill="#333"><path d="M12 4.5C7 4.5 2.73 7.61 1 12c1.73 4.39 6 7.5 11 7.5s9.27-3.11 11-7.5c-1.73-4.39-6-7.5-11-7.5zM12 17c-2.76 0-5-2.24-5-5s2.24-5 5-5 5 2.24 5 5-2.24 5-5 5zm0-8c-1.66 0-3 1.34-3 3s1.34 3 3 3 3-1.34 3-3-1.34-3-3-3z"/></svg>' +
                '</div>' +
            '</div>' +
            '<div id="ceAdminErr" style="color:#e81123; font-size:12px; height:15px; margin-bottom:15px;"></div>' +
            '<div class="myCloudButtons" style="justify-content: flex-end; margin-top:0;">' +
                '<button onclick="myCloudCloseModal()" style="margin-right:10px;">' + ceEscHtml(L.cancel || 'Cancel') + '</button>' +
                '<button id="ceAdminAuthBtn" style="background:var(--accent-primary); color:#fff; border:none; min-width:80px;">' + ceEscHtml(L.am_auth_connect || 'Connect') + '</button>' +
            '</div>' +
        '</div>';

    const btn = document.getElementById('ceAdminAuthBtn');
    const err = document.getElementById('ceAdminErr');
    
    const bindInputEvents = () => {
        const input = document.getElementById('ceAdminPwdInput');
        const toggle = document.getElementById('ceAdminToggleVis');
        if (!input || !toggle) return;
        
        input.focus();
        
        toggle.onclick = () => {
            const isMasked = input.type === 'password';
            input.type = isMasked ? 'text' : 'password';
            toggle.style.opacity = isMasked ? '1' : '0.5';
        };

        input.onkeydown = (e) => { 
            if (e.key === 'Enter') {
                e.preventDefault();
                doAuth(); 
            }
        };
    };

    const restoreInput = () => {
        btn.textContent = L.am_auth_connect || 'Connect';
        btn.disabled = false;
        const container = document.getElementById('ceAdminPwdContainer');
        container.innerHTML =
            honeypotHtml +
            '<input type="password" id="ceAdminPwdInput" class="myCloudInlineInput" placeholder="' + ceEscHtml(L.am_auth_pwd_ph || 'Password...') + '" ' +
                'autocomplete="new-password one-time-code" spellcheck="false" autocorrect="off" autocapitalize="off" data-lpignore="true" ' +
                'style="width:100%; box-sizing:border-box; padding:10px; padding-right:40px; margin-bottom:10px; border-radius:4px; font-size:16px;">' +
            '<div id="ceAdminToggleVis" style="position:absolute; right:10px; top:10px; cursor:pointer; opacity:0.5; user-select:none;" title="Show/Hide">' +
                '<svg viewBox="0 0 24 24" width="20" height="20" fill="#333"><path d="M12 4.5C7 4.5 2.73 7.61 1 12c1.73 4.39 6 7.5 11 7.5s9.27-3.11 11-7.5c-1.73-4.39-6-7.5-11-7.5zM12 17c-2.76 0-5-2.24-5-5s2.24-5 5-5 5 2.24 5 5-2.24 5-5 5zm0-8c-1.66 0-3 1.34-3 3s1.34 3 3 3 3-1.34 3-3-1.34-3-3-3z"/></svg>' +
            '</div>';
        bindInputEvents();
    };

    const doAuth = () => {
        const input = document.getElementById('ceAdminPwdInput');
        if (!input) return;
        
        const pwd = input.value;
        if (!pwd) return;
        
        btn.textContent = '...'; 
        btn.disabled = true; 
        
        const container = document.getElementById('ceAdminPwdContainer');
        container.innerHTML = '<div style="height:42px; display:flex; align-items:center; justify-content:center; color:#666; font-size:14px; margin-bottom:10px;">' + ceEscHtml(L.loading || 'Connecting...') + '</div>';

        setTimeout(() => {
            const fd = new URLSearchParams();
            fd.append('myCloud_action', 'admin_auth');
            fd.append('myCloud_key', myCloudState.key);
            if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
            fd.append('password', pwd);

            window._origFetch('', { method: 'POST', body: fd })
                .then(r => r.json())
                .then(resp => {
                    if (resp.status === 'OK') {
                        window.myCloudSetAdminNonce(myCloudState.key, resp.admin_nonce || '');
                        if (typeof myCloudCloseModal === 'function') myCloudCloseModal();
                        else overlay.style.display = 'none';
                        if (onSuccess) setTimeout(onSuccess, 300);
                    } else {
                        err.textContent = resp.msg || L.am_auth_failed || 'Auth failed.';
                        restoreInput();
                    }
                }).catch(() => {
                    err.textContent = L.am_auth_net_err || 'Network Error';
                    restoreInput();
                });
        }, 400); 
    };

    btn.onclick = doAuth;
    setTimeout(bindInputEvents, 100);
}

window.myCloudAction_Permissions = function() {
    const L = typeof myCloud_LANG !== 'undefined' ? myCloud_LANG : {};
    const files = myCloudState.selectedFiles;
    if (files.length === 0) return;
    
    myCloudAPI('get_users_groups', {}, function(res) {
        const users = res.users || [];
        const groups = res.groups || [];
        
        const overlay = document.getElementById('myCloudModalOverlay');
        const modal = document.getElementById('myCloudModal');
        if (typeof myCloudResetModal === 'function') myCloudResetModal();
        
        overlay.style.display = 'flex';
        modal.className = 'myCloudModal';
        modal.style.maxWidth = '450px';
        
        const hasDir = files.some(function(f) {
            const item = myCloudState.allItems.find(function(i) { return i.name === f; });
            return item && item.size === 'DIR';
        });
        
        let curOwner = '', curGroup = '', curPerms = '';
        if (files.length === 1) {
            const item = myCloudState.allItems.find(function(i) { return i.name === files[0]; });
            if (item && item.owner) {
                const parts = item.owner.split(':');
                curOwner = parts[0] || '';
                curGroup = parts[1] || '';
            }
            if (item && item.perms) curPerms = item.perms;
        }

        const userOpts = users.map(function(u) {
            const safeU = ceEscHtml(u);
            return '<option value="' + safeU + '" ' + (u === curOwner ? 'selected' : '') + '>' + safeU + '</option>';
        }).join('');
        const groupOpts = groups.map(function(g) {
            const safeG = ceEscHtml(g);
            return '<option value="' + safeG + '" ' + (g === curGroup ? 'selected' : '') + '>' + safeG + '</option>';
        }).join('');

        const isR = function(idx, mask) { return curPerms ? (parseInt(curPerms[idx], 8) & mask) > 0 : false; };

        let html = 
            '<div class="myCloudModalHeader">' + ceEscHtml(L.am_title || 'Change Ownership & Permissions') + '</div>' +
             '<div class="myCloudModalBody" style="padding: 20px;">' +
                 '<div style="display:flex; gap:15px; margin-bottom: 20px;">' +
                     '<div style="flex:1;">' +
                        '<label style="display:block; font-size:13px; font-weight:600; margin-bottom:6px;">' + ceEscHtml(L.am_owner || 'Owner') + '</label>' +
                        '<select id="am_owner" class="myCloudInlineInput" style="width:100%;"><option value="">' + ceEscHtml(L.am_no_change || '-- No Change --') + '</option>' + userOpts + '</select>' +
                     '</div>' +
                     '<div style="flex:1;">' +
                        '<label style="display:block; font-size:13px; font-weight:600; margin-bottom:6px;">' + ceEscHtml(L.am_group || 'Group') + '</label>' +
                        '<select id="am_group" class="myCloudInlineInput" style="width:100%;"><option value="">' + ceEscHtml(L.am_no_change || '-- No Change --') + '</option>' + groupOpts + '</select>' +
                     '</div>' +
                 '</div>' +
                 
                 '<div style="margin-bottom:12px;">' +
                     '<label style="font-size:13px; font-weight:600; cursor:pointer; display:flex; align-items:center; gap:6px;">' +
                         '<input type="checkbox" id="am_change_perms" ' + (files.length === 1 ? 'checked' : '') + ' class="myCloudCheckbox" style="margin:0;">' +
                         ceEscHtml(L.am_modify_perms || 'Modify Permissions') +
                    '</label>' +
                 '</div>' +
                 
                 '<table style="width:100%; text-align:center; border-collapse:collapse; margin-bottom:20px; font-size:13px;" id="am_perms_table">' +
                     '<tr style="background:var(--gray-10); border-bottom:1px solid var(--border-default);">' +
                        '<th style="padding:8px; text-align:left;">' + ceEscHtml(L.am_class || 'Class') + '</th>' +
                        '<th>' + ceEscHtml(L.am_read || 'Read') + '</th>' +
                        '<th>' + ceEscHtml(L.am_write || 'Write') + '</th>' +
                        '<th>' + ceEscHtml(L.am_execute || 'Execute') + '</th>' +
                     '</tr>' +
                     '<tr style="border-bottom:1px solid var(--border-subtle);">' +
                        '<td style="text-align:left; padding:8px;">' + ceEscHtml(L.am_owner || 'Owner') + '</td>' +
                         '<td><input type="checkbox" id="am_u_r" class="myCloudCheckbox" ' + (isR(1,4)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_u_w" class="myCloudCheckbox" ' + (isR(1,2)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_u_x" class="myCloudCheckbox" ' + (isR(1,1)?'checked':'') + '></td>' +
                     '</tr>' +
                     '<tr style="border-bottom:1px solid var(--border-subtle);">' +
                        '<td style="text-align:left; padding:8px;">' + ceEscHtml(L.am_group || 'Group') + '</td>' +
                         '<td><input type="checkbox" id="am_g_r" class="myCloudCheckbox" ' + (isR(2,4)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_g_w" class="myCloudCheckbox" ' + (isR(2,2)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_g_x" class="myCloudCheckbox" ' + (isR(2,1)?'checked':'') + '></td>' +
                     '</tr>' +
                     '<tr>' +
                        '<td style="text-align:left; padding:8px;">' + ceEscHtml(L.am_others || 'Others') + '</td>' +
                         '<td><input type="checkbox" id="am_o_r" class="myCloudCheckbox" ' + (isR(3,4)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_o_w" class="myCloudCheckbox" ' + (isR(3,2)?'checked':'') + '></td>' +
                         '<td><input type="checkbox" id="am_o_x" class="myCloudCheckbox" ' + (isR(3,1)?'checked':'') + '></td>' +
                     '</tr>' +
                 '</table>';
                 
         if (hasDir) {
             html += 
                 '<div style="margin-bottom:15px; padding:10px; background:var(--warning-light); border:1px solid rgba(216, 59, 1, 0.3); border-radius:4px;">' +
                     '<label style="font-size:13px; font-weight:600; cursor:pointer; display:flex; align-items:center; gap:6px; color:var(--warning);">' +
                         '<input type="checkbox" id="am_recursive" class="myCloudCheckbox" style="margin:0;">' +
                        ceEscHtml(L.am_recursive || 'Apply recursively to all contents') +
                     '</label>' +
                 '</div>';
         }
                 
         html += 
                 '<div class="myCloudButtons" style="margin-top:0;">' +
                    '<button onclick="myCloudCloseModal()" style="margin-right:10px;">' + ceEscHtml(L.cancel || 'Cancel') + '</button>' +
                    '<button id="am_apply_btn" style="background:var(--accent-primary); color:#fff; border:none; padding:6px 20px;">' + ceEscHtml(L.am_apply || 'Apply') + '</button>' +
                 '</div>' +
             '</div>';

        modal.innerHTML = html;

        const togglePerms = function() {
            const active = document.getElementById('am_change_perms').checked;
            const tbl = document.getElementById('am_perms_table');
            tbl.style.opacity = active ? '1' : '0.4';
            tbl.style.pointerEvents = active ? 'auto' : 'none';
        };
        document.getElementById('am_change_perms').onchange = togglePerms;
        togglePerms();

        document.getElementById('am_apply_btn').onclick = function() {
            const owner = document.getElementById('am_owner').value;
            const group = document.getElementById('am_group').value;
            let perms = '';
            if (document.getElementById('am_change_perms').checked) {
                const val = function(id) { return document.getElementById(id).checked; };
                const u = (val('am_u_r')?4:0) + (val('am_u_w')?2:0) + (val('am_u_x')?1:0);
                const g = (val('am_g_r')?4:0) + (val('am_g_w')?2:0) + (val('am_g_x')?1:0);
                const o = (val('am_o_r')?4:0) + (val('am_o_w')?2:0) + (val('am_o_x')?1:0);
                perms = '0' + u + g + o;
            }
            const rec = hasDir && document.getElementById('am_recursive').checked;

            myCloudCloseModal();
            myCloudAPI('apply_permissions', {
                paths: JSON.stringify(files),
                owner: owner,
                group: group,
                perms: perms,
                recursive: rec
            }, function() {
                if (myCloudState.isCommanderMode) {
                    refreshCommanderPane(myCloudState.commanderActive);
                } else {
                    myCloudFetchDirectory(myCloudState.currentDir);
                }
            });
        };
    });
};

// ============================================================================
// FULL-FEATURED LOW-LATENCY XTERM.JS SSH CLIENT
// ============================================================================
let _ceXtermLoaded = false;
function ceEnsureXtermAssets(cb) {
    if (_ceXtermLoaded && window.Terminal && window.FitAddon) return cb();
    const loadScript = (src) => new Promise((res, rej) => {
        const s = document.createElement('script');
        s.src = src; s.onload = res; s.onerror = rej;
        document.head.appendChild(s);
    });
    const loadCss = () => new Promise((res) => {
        if (document.getElementById('ce_xterm_css')) return res();
        const link = document.createElement('link');
        link.id = 'ce_xterm_css';
        link.rel = 'stylesheet';
        link.href = 'https://cdn.jsdelivr.net/npm/xterm@5.3.0/css/xterm.min.css';
        const done = () => { clearTimeout(t); res(); };
        const t = setTimeout(done, 1500);
        link.onload = done;
        link.onerror = done;
        document.head.appendChild(link);
    });
    Promise.all([
        loadCss(),
        window.Terminal ? Promise.resolve() : loadScript('https://cdn.jsdelivr.net/npm/xterm@5.3.0/lib/xterm.min.js'),
        window.FitAddon ? Promise.resolve() : loadScript('https://cdn.jsdelivr.net/npm/xterm-addon-fit@0.8.0/lib/xterm-addon-fit.min.js'),
        window.WebLinksAddon ? Promise.resolve() : loadScript('https://cdn.jsdelivr.net/npm/xterm-addon-web-links@0.9.0/lib/xterm-addon-web-links.min.js')
    ]).then(() => {
        _ceXtermLoaded = true;
        cb();
    }).catch(err => console.error('Failed to load xterm.js assets:', err));
}

function ceUtf8ToBase64(str) {
    const bytes = new TextEncoder().encode(str);
    let bin = '';
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
}

function ceBase64ToUint8(b64) {
    const bin = atob(b64);
    const len = bin.length;
    const bytes = new Uint8Array(len);
    for (let i = 0; i < len; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
}

window.myCloudOpenSshTerminal = window.myCloudAction_Terminal = function(customCwd) {
    const L = typeof myCloud_LANG !== 'undefined' ? myCloud_LANG : {};
    const validCustomCwd = (typeof customCwd === 'string' && customCwd.trim() !== '') ? customCwd.trim() : '';
    const targetCwd = validCustomCwd || (typeof myCloudState !== 'undefined' ? myCloudState.currentDir : '/') || '/';

    ceEnsureXtermAssets(() => {
        const overlay = document.getElementById('myCloudModalOverlay');
        const modal = document.getElementById('myCloudModal');
        if (!overlay || !modal) return;
        if (typeof myCloudResetModal === 'function') myCloudResetModal();

        const initW = Math.min(Math.round(window.innerWidth * 0.9), 1280);
        const initH = Math.round(window.innerHeight * 0.82);

        overlay.style.display = 'flex';
        overlay.style.zIndex = '16000';
        modal.className = 'myCloudModal';
        modal.style.position = 'relative';
        modal.style.left = '0px';
        modal.style.top = '0px';
        modal.style.width = initW + 'px';
        modal.style.maxWidth = '100vw';
        modal.style.height = initH + 'px';
        modal.style.maxHeight = '100vh';
        modal.style.minWidth = '360px';
        modal.style.minHeight = '220px';
        modal.style.setProperty('display', 'flex', 'important');
        modal.style.setProperty('flex-direction', 'column', 'important');
        modal.style.padding = '0';
        modal.style.overflow = 'hidden';

        modal.innerHTML =
            '<div class="myCloudModalHeader" style="display:flex; align-items:center; justify-content:space-between; padding:10px 16px; background:#1e1e1e; color:#f0f0f0; border-bottom:1px solid #333; user-select:none;">' +
                '<div style="display:flex; align-items:center; gap:10px; min-width:0;">' +
                    '<span id="ceSshStatusDot" style="width:10px; height:10px; border-radius:50%; background:#f59e0b; display:inline-block; flex-shrink:0;"></span>' +
                    '<strong style="font-family:monospace; font-size:14px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">SSH Terminal - ' + ceEscHtml(targetCwd) + '</strong>' +
                    '<span id="ceSshSizeBadge" style="font-family:monospace; font-size:11px; color:#888; flex-shrink:0;"></span>' +
                '</div>' +
                '<div style="display:flex; gap:8px; flex-shrink:0;">' +
                    '<button id="ceSshReconnectBtn" style="background:#2d2d2d; color:#ddd; border:1px solid #444; border-radius:4px; padding:4px 10px; cursor:pointer; font-size:12px;">Reconnect</button>' +
                    '<button id="ceSshMaxBtn" style="background:#2d2d2d; color:#ddd; border:1px solid #444; border-radius:4px; padding:4px 10px; cursor:pointer; font-size:12px;">Fullscreen</button>' +
                    '<button id="ceSshCloseBtn" style="background:#e81123; color:#fff; border:none; border-radius:4px; padding:4px 12px; cursor:pointer; font-size:12px;">' + ceEscHtml(L.close || 'Close') + '</button>' +
                '</div>' +
            '</div>' +
            '<div id="ceSshTermContainer" style="flex:1; width:100%; min-height:0; background:#0c0c0c; padding:6px; box-sizing:border-box; overflow:hidden;"></div>';

        const container = document.getElementById('ceSshTermContainer');
        const statusDot = document.getElementById('ceSshStatusDot');
        const sizeBadge = document.getElementById('ceSshSizeBadge');
        const maxBtn = document.getElementById('ceSshMaxBtn');

        const term = new window.Terminal({
            cursorBlink: true,
            cursorStyle: 'block',
            fontSize: 14,
            fontFamily: 'Consolas, "Liberation Mono", Menlo, Courier, monospace',
            scrollback: 10000,
            allowProposedApi: true,
            theme: {
                background: '#0c0c0c',
                foreground: '#cccccc',
                cursor: '#ffffff',
                selectionBackground: 'rgba(255, 255, 255, 0.3)'
            }
        });

        const fitAddon = new window.FitAddon.FitAddon();
        term.loadAddon(fitAddon);
        if (window.WebLinksAddon) {
            term.loadAddon(new window.WebLinksAddon.WebLinksAddon());
        }
        term.open(container);
        term.focus();

        let abortCtrl = null;
        let writeBuffer = '';
        let writeTimer = null;
        let isSending = false;
        let resizeTimer = null;
        let fitRaf = null;
        let isClosed = false;
        let isMax = false;
        let prevGeom = null;

        const fitTerminal = () => {
            if (isClosed || !container || !term || !term.element) return;
            const headerEl = modal.querySelector('.myCloudModalHeader');
            const headerH = headerEl ? headerEl.offsetHeight : 0;
            if (modal.clientHeight > headerH) {
                container.style.height = Math.max(80, modal.clientHeight - headerH) + 'px';
            }

            let targetCols = 0;
            let targetRows = 0;

            // 1. Try FitAddon first
            try {
                const proposed = fitAddon && typeof fitAddon.proposeDimensions === 'function'
                    ? fitAddon.proposeDimensions()
                    : null;
                if (proposed && Number.isFinite(proposed.cols) && Number.isFinite(proposed.rows) && proposed.cols >= 2 && proposed.rows >= 1) {
                    targetCols = proposed.cols;
                    targetRows = proposed.rows;
                }
            } catch (e) {
                console.warn('[SSH FitAddon]', e);
            }

            // 2. Version-independent fallback (xterm v3/v4/v5)
            const cs = window.getComputedStyle(container);
            const padX = (parseFloat(cs.paddingLeft) || 0) + (parseFloat(cs.paddingRight) || 0);
            const padY = (parseFloat(cs.paddingTop) || 0) + (parseFloat(cs.paddingBottom) || 0);
            const core = term._core;
            const dims = core && core._renderService ? core._renderService.dimensions : null;
            let cellW = (dims && dims.css && dims.css.cell && dims.css.cell.width)
                || (dims && dims.actualCellWidth)
                || 0;
            let cellH = (dims && dims.css && dims.css.cell && dims.css.cell.height)
                || (dims && dims.actualCellHeight)
                || 0;

            if (!cellW || !cellH) {
                const screenEl = term.element.querySelector('.xterm-screen');
                if (screenEl && screenEl.offsetWidth > 0 && screenEl.offsetHeight > 0 && term.cols > 0 && term.rows > 0) {
                    cellW = screenEl.offsetWidth / term.cols;
                    cellH = screenEl.offsetHeight / term.rows;
                }
            }
            if (!cellW || !cellH) {
                const probe = document.createElement('span');
                probe.textContent = 'WWWWWWWWWW';
                probe.style.cssText = 'position:absolute; visibility:hidden; white-space:pre; font-size:' + (term.options.fontSize || 14) + 'px; font-family:' + (term.options.fontFamily || 'monospace') + '; line-height:1.2;';
                container.appendChild(probe);
                const rect = probe.getBoundingClientRect();
                probe.remove();
                cellW = rect.width > 0 ? (rect.width / 10) : 8.4;
                cellH = rect.height > 0 ? rect.height : 17;
            }

            const scrollW = (core && core.viewport && Number.isFinite(core.viewport.scrollBarWidth) && core.viewport.scrollBarWidth > 0)
                ? core.viewport.scrollBarWidth
                : 16;
            const availW = Math.max(0, container.clientWidth - padX - scrollW);
            const availH = Math.max(0, container.clientHeight - padY);

            if (availW > 0 && availH > 0 && cellW > 0 && cellH > 0) {
                const calcCols = Math.max(20, Math.min(500, Math.floor(availW / cellW)));
                const calcRows = Math.max(5, Math.min(200, Math.floor(availH / cellH)));
                if (!targetCols || !targetRows || (targetCols === 80 && targetRows === 24 && (calcCols !== 80 || calcRows !== 24))) {
                    targetCols = calcCols;
                    targetRows = calcRows;
                }
            }

            if (targetCols >= 2 && targetRows >= 1 && (term.cols !== targetCols || term.rows !== targetRows)) {
                term.resize(targetCols, targetRows);
            }
            if (sizeBadge) sizeBadge.textContent = term.cols + '×' + term.rows;
        };

        fitTerminal();

        const getActiveNonce = () => typeof window.myCloudGetAdminNonce === 'function'
            ? window.myCloudGetAdminNonce(myCloudState.key)
            : (window.myCloudAdminNonce || '');

        // Coalesced micro-batch writer: batches fast typing/pasting into 12ms frames
        // and serializes in-flight POSTs so keystrokes never arrive out-of-order.
        const flushWriteBuffer = () => {
            writeTimer = null;
            if (isClosed || isSending || writeBuffer === '') return;
            const chunk = writeBuffer;
            writeBuffer = '';
            isSending = true;

            const fd = new URLSearchParams();
            fd.append('myCloud_action', 'ssh_write');
            fd.append('myCloud_key', myCloudState.key);
            fd.append('admin_nonce', getActiveNonce());
            if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
            fd.append('data', ceUtf8ToBase64(chunk));

            (window._origFetch || window.fetch)('', { method: 'POST', body: fd, keepalive: true })
                .catch(() => {})
                .finally(() => {
                    isSending = false;
                    if (!isClosed && writeBuffer !== '') flushWriteBuffer();
                });
        };

        const queueInput = (data) => {
            if (isClosed) return;
            writeBuffer += data;
            if (!writeTimer && !isSending) {
                writeTimer = setTimeout(flushWriteBuffer, 12);
            }
        };

        term.onData(data => queueInput(data));

        const sendResize = (cols, rows) => {
            if (isClosed) return;
            clearTimeout(resizeTimer);
            const fd = new URLSearchParams();
            fd.append('myCloud_action', 'ssh_resize');
            fd.append('myCloud_key', myCloudState.key);
            fd.append('admin_nonce', getActiveNonce());
            if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
            fd.append('cols', String(cols));
            fd.append('rows', String(rows));
            (window._origFetch || window.fetch)('', { method: 'POST', body: fd })
                .then(r => r.json())
                .then(res => {
                    if (res && res.admin_nonce && typeof window.myCloudSetAdminNonce === 'function') {
                        window.myCloudSetAdminNonce(myCloudState.key, res.admin_nonce);
                    } else if (res && res.status !== 'OK') {
                        console.warn('ssh_resize rejected:', res);
                    }
                })
                .catch(err => console.warn('ssh_resize failed:', err));
        };

        term.onResize(size => {
            if (sizeBadge) sizeBadge.textContent = size.cols + '×' + size.rows;
            clearTimeout(resizeTimer);
            resizeTimer = setTimeout(() => sendResize(size.cols, size.rows), 60);
        });

        const scheduleFit = () => {
            if (fitRaf) cancelAnimationFrame(fitRaf);
            fitRaf = requestAnimationFrame(() => {
                fitRaf = null;
                fitTerminal();
            });
        };

        // 8-direction interactive resize handles (anchored against flex centering)
        let activeResizeMove = null;
        let activeResizeEnd = null;
        const resizeHandles = [
            { dir: 'e',  css: 'top:8px; right:0; bottom:16px; width:6px; cursor:ew-resize;' },
            { dir: 'w',  css: 'top:8px; left:0; bottom:16px; width:6px; cursor:ew-resize;' },
            { dir: 's',  css: 'left:16px; right:16px; bottom:0; height:6px; cursor:ns-resize;' },
            { dir: 'n',  css: 'left:16px; right:16px; top:0; height:6px; cursor:ns-resize;' },
            { dir: 'se', css: 'right:0; bottom:0; width:16px; height:16px; cursor:nwse-resize; background:linear-gradient(135deg, transparent 48%, rgba(255,255,255,0.32) 48%, rgba(255,255,255,0.32) 58%, transparent 58%, transparent 70%, rgba(255,255,255,0.32) 70%, rgba(255,255,255,0.32) 80%, transparent 80%);' },
            { dir: 'sw', css: 'left:0; bottom:0; width:14px; height:14px; cursor:nesw-resize;' },
            { dir: 'ne', css: 'right:0; top:0; width:14px; height:14px; cursor:nesw-resize;' },
            { dir: 'nw', css: 'left:0; top:0; width:14px; height:14px; cursor:nwse-resize;' }
        ];

        const stopActiveResize = () => {
            if (activeResizeMove) {
                document.removeEventListener('mousemove', activeResizeMove);
                document.removeEventListener('touchmove', activeResizeMove);
                activeResizeMove = null;
            }
            if (activeResizeEnd) {
                document.removeEventListener('mouseup', activeResizeEnd);
                document.removeEventListener('touchend', activeResizeEnd);
                activeResizeEnd = null;
            }
            document.body.style.userSelect = '';
        };

        resizeHandles.forEach(h => {
            const el = document.createElement('div');
            el.className = 'ce-ssh-resize-handle';
            el.style.cssText = 'position:absolute; z-index:30; touch-action:none; ' + h.css;

            const onStart = (e) => {
                e.preventDefault();
                e.stopPropagation();
                if (isMax) {
                    isMax = false;
                    modal.style.borderRadius = '';
                    if (maxBtn) maxBtn.textContent = 'Fullscreen';
                }
                const pt = e.touches ? e.touches[0] : e;
                const startX = pt.clientX;
                const startY = pt.clientY;
                const startW = modal.offsetWidth;
                const startH = modal.offsetHeight;
                const startLeft = parseFloat(modal.style.left) || 0;
                const startTop = parseFloat(modal.style.top) || 0;

                document.body.style.userSelect = 'none';

                activeResizeMove = (mv) => {
                    const p = mv.touches ? mv.touches[0] : mv;
                    const dx = p.clientX - startX;
                    const dy = p.clientY - startY;
                    const minW = 360, minH = 220;
                    const maxW = window.innerWidth, maxH = window.innerHeight;

                    let newW = startW, newH = startH, newLeft = startLeft, newTop = startTop;
                    if (h.dir.includes('e')) {
                        newW = Math.max(minW, Math.min(maxW, startW + dx));
                        newLeft = startLeft + (newW - startW) / 2;
                    } else if (h.dir.includes('w')) {
                        newW = Math.max(minW, Math.min(maxW, startW - dx));
                        newLeft = startLeft - (newW - startW) / 2;
                    }
                    if (h.dir.includes('s')) {
                        newH = Math.max(minH, Math.min(maxH, startH + dy));
                        newTop = startTop + (newH - startH) / 2;
                    } else if (h.dir.includes('n')) {
                        newH = Math.max(minH, Math.min(maxH, startH - dy));
                        newTop = startTop - (newH - startH) / 2;
                    }

                    modal.style.width = Math.round(newW) + 'px';
                    modal.style.height = Math.round(newH) + 'px';
                    modal.style.left = Math.round(newLeft) + 'px';
                    modal.style.top = Math.round(newTop) + 'px';
                    scheduleFit();
                };

                activeResizeEnd = () => {
                    stopActiveResize();
                    fitTerminal();
                    sendResize(term.cols, term.rows);
                    term.focus();
                };

                if (e.type === 'touchstart') {
                    document.addEventListener('touchmove', activeResizeMove, { passive: false });
                    document.addEventListener('touchend', activeResizeEnd);
                } else {
                    document.addEventListener('mousemove', activeResizeMove);
                    document.addEventListener('mouseup', activeResizeEnd);
                }
            };

            el.addEventListener('mousedown', onStart);
            el.addEventListener('touchstart', onStart, { passive: false });
            modal.appendChild(el);
        });

        const onWinResize = () => {
            if (isMax) {
                modal.style.width = '100vw';
                modal.style.height = '100vh';
            } else {
                if (modal.offsetWidth > window.innerWidth) modal.style.width = window.innerWidth + 'px';
                if (modal.offsetHeight > window.innerHeight) modal.style.height = window.innerHeight + 'px';
            }
            scheduleFit();
        };
        window.addEventListener('resize', onWinResize);

        const resizeObserver = new ResizeObserver(() => scheduleFit());
        resizeObserver.observe(container);

        const cleanupTerminal = (skipModalClose = false) => {
            if (isClosed) return;
            isClosed = true;
            window.myCloudBeforeCloseCallback = null;
            clearTimeout(writeTimer);
            clearTimeout(resizeTimer);
            if (fitRaf) cancelAnimationFrame(fitRaf);
            stopActiveResize();
            window.removeEventListener('resize', onWinResize);
            resizeObserver.disconnect();
            if (abortCtrl) abortCtrl.abort();
            try { term.dispose(); } catch (e) {}
            if (!skipModalClose) {
                modal.style.width = '';
                modal.style.maxWidth = '';
                modal.style.height = '';
                modal.style.maxHeight = '';
                modal.style.minWidth = '';
                modal.style.minHeight = '';
                modal.style.left = '';
                modal.style.top = '';
                modal.style.borderRadius = '';
                modal.style.padding = '';
                if (typeof myCloudCloseModal === 'function') myCloudCloseModal();
                else overlay.style.display = 'none';
            }
        };

        window.myCloudBeforeCloseCallback = () => {
            cleanupTerminal(true);
            return true;
        };

        const connectStream = () => {
            if (abortCtrl) abortCtrl.abort();
            const myCtrl = new AbortController();
            abortCtrl = myCtrl;
            statusDot.style.background = '#f59e0b';

            fitTerminal();
            const fd = new URLSearchParams();
            fd.append('myCloud_action', 'ssh_stream');
            fd.append('myCloud_key', myCloudState.key);
            fd.append('admin_nonce', getActiveNonce());
            if (typeof myCloudCsrfToken !== 'undefined') fd.append('myCloud_token', myCloudCsrfToken);
            fd.append('cols', String(term.cols || 120));
            fd.append('rows', String(term.rows || 36));
            fd.append('cwd', targetCwd);

            (window._origFetch || window.fetch)('', {
                method: 'POST',
                body: fd,
                signal: myCtrl.signal
            }).then(async response => {
                if (myCtrl !== abortCtrl || isClosed) return;
                if (!response.ok || !response.body) {
                    throw new Error('HTTP ' + response.status);
                }
                const cType = (response.headers && response.headers.get('content-type')) || '';
                if (cType.includes('application/json')) {
                    const errJson = await response.json();
                    statusDot.style.background = '#ef4444';
                    if (errJson && errJson.code === 'AUTH_REQUIRED') {
                        cleanupTerminal();
                        myCloudPromptAdminAuth(() => window.myCloudOpenSshTerminal(targetCwd));
                        return;
                    }
                    term.writeln('\r\n\x1b[31;1m[Error]\x1b[0m ' + (errJson.msg || 'Failed to start SSH stream.'));
                    return;
                }

                statusDot.style.background = '#10b981';
                fitTerminal();
                sendResize(term.cols || 120, term.rows || 36);
                const reader = response.body.getReader();
                const decoder = new TextDecoder('utf-8');
                let sseBuffer = '';

                while (true) {
                    const { value, done } = await reader.read();
                    if (done) {
                        if (myCtrl === abortCtrl) cleanupTerminal();
                        break;
                    }
                    sseBuffer += decoder.decode(value, { stream: true });

                    let boundary;
                    while ((boundary = sseBuffer.indexOf('\n\n')) !== -1) {
                        const rawEvent = sseBuffer.slice(0, boundary);
                        sseBuffer = sseBuffer.slice(boundary + 2);

                        const lines = rawEvent.split('\n');
                        for (const line of lines) {
                            if (line.startsWith('data: ')) {
                                const payload = line.slice(6).trim();
                                if (!payload || payload === '":ping"') continue;
                                if (payload === '":exit"') {
                                    if (myCtrl === abortCtrl) cleanupTerminal();
                                    return;
                                }
                                try {
                                    const parsed = JSON.parse(payload);
                                    if (parsed && typeof parsed === 'object' && parsed._resize_debug) {
                                        console.debug('[SSH Resize Server]', parsed._resize_debug);
                                        continue;
                                    }
                                    if (typeof parsed === 'string' && parsed && parsed !== ':ping' && parsed !== ':exit') {
                                        term.write(ceBase64ToUint8(parsed));
                                    }
                                } catch (e) {}
                            }
                        }
                    }
                }
                statusDot.style.background = '#ef4444';
            }).catch(err => {
                if (err.name !== 'AbortError' && myCtrl === abortCtrl) {
                    cleanupTerminal();
                }
            });
        };

        connectStream();

        maxBtn.onclick = () => {
            isMax = !isMax;
            if (isMax) {
                prevGeom = {
                    width: modal.style.width,
                    height: modal.style.height,
                    left: modal.style.left,
                    top: modal.style.top
                };
                modal.style.width = '100vw';
                modal.style.height = '100vh';
                modal.style.left = '0px';
                modal.style.top = '0px';
                modal.style.borderRadius = '0';
                maxBtn.textContent = 'Restore';
            } else {
                modal.style.width = (prevGeom && prevGeom.width) || (initW + 'px');
                modal.style.height = (prevGeom && prevGeom.height) || (initH + 'px');
                modal.style.left = (prevGeom && prevGeom.left) || '0px';
                modal.style.top = (prevGeom && prevGeom.top) || '0px';
                modal.style.borderRadius = '';
                maxBtn.textContent = 'Fullscreen';
            }
            setTimeout(() => {
                fitTerminal();
                sendResize(term.cols, term.rows);
                term.focus();
            }, 30);
        };

        document.getElementById('ceSshReconnectBtn').onclick = () => {
            term.clear();
            connectStream();
            term.focus();
        };

        document.getElementById('ceSshCloseBtn').onclick = () => cleanupTerminal();
    });
};

// ============================================================================
// SFTP AUTO-LOGIN CLOUDLIST MANAGER (Toolbar Button + Encrypted Editor Modal)
// ============================================================================
(function() {
    if (!window.ceCloudlistEnabled) return;

    const CL_ICON = (typeof myCloudSvg !== 'undefined' && myCloudSvg.admin_cloudlist)
        ? myCloudSvg.admin_cloudlist
        : '<svg viewBox="0 0 24 24" style="fill:none !important; stroke:currentColor !important; stroke-width:1.5 !important; stroke-linecap:round !important; stroke-linejoin:round !important;"><circle cx="7.5" cy="15.5" r="4.5"/><path d="M21 2l-9.6 9.6"/><path d="M15.5 7.5l3 3L22 7l-3-3"/></svg>';

    if (typeof myCloudSvg !== 'undefined' && !myCloudSvg.admin_cloudlist) {
        myCloudSvg.admin_cloudlist = CL_ICON;
    }

    function ceCreateCloudlistToolbarBtn(mode) {
        const L = typeof myCloud_LANG !== 'undefined' ? myCloud_LANG : {};
        const label = L.am_cloudlist_btn || 'Auto-Login List';
        const btn = document.createElement('button');
        btn.dataset.action = 'admin_cloudlist';
        btn.title = L.am_cloudlist_tip || 'Manage encrypted SFTP auto-login list';
        if (mode === 'ribbon') {
            btn.className = 'ce-ribbon-sub-btn ce-btn-type-full';
            btn.dataset.origType = 'full';
            btn.style.justifyContent = 'flex-start';
            btn.style.padding = '4px 8px';
            btn.style.flex = '1';
            btn.innerHTML = '<span class="myCloudIcon">' + CL_ICON + '</span><span class="ce-btn-text">' + ceEscHtml(label) + '</span>';
        } else {
            btn.innerHTML = '<span class="myCloudIcon">' + CL_ICON + '</span><span>' + ceEscHtml(label) + '</span>';
        }
        btn.onclick = function(e) {
            e.stopPropagation();
            if (typeof myCloudCloseFloatingMenu === 'function') myCloudCloseFloatingMenu();
            window.myCloudOpenCloudlistModal();
        };
        return btn;
    }

    // 1. Hook Stacked Ribbon (Floating & Pinned) so Cloudlist sits right next to Terminal
    if (typeof window.myCloudGenerateRibbonInnerDOM === 'function' && !window._ceCloudlistRibbonPatched) {
        window._ceCloudlistRibbonPatched = true;
        const _origGenRibbon = window.myCloudGenerateRibbonInnerDOM;
        window.myCloudGenerateRibbonInnerDOM = function(container, tabData, createBtnFn, hideDisabled, isPinned) {
            const res = _origGenRibbon.apply(this, arguments);
            if (
                window.ceCloudlistEnabled &&
                tabData && tabData.id === 'tab_admin' &&
                typeof myCloudUserRole !== 'undefined' && myCloudUserRole === 'admin_mode' &&
                !container.querySelector('button[data-action="admin_cloudlist"]')
            ) {
                const termBtn = container.querySelector('button[data-action="terminal"]');
                if (termBtn) {
                    termBtn.insertAdjacentElement('afterend', ceCreateCloudlistToolbarBtn('ribbon'));
                }
            }
            return res;
        };
    }

    // 2. Hook Flat Toolbar so Cloudlist sits right next to Terminal when unstacked
    if (typeof window.myCloudRenderToolbar === 'function' && !window._ceCloudlistToolbarPatched) {
        window._ceCloudlistToolbarPatched = true;
        const _origRenderToolbar = window.myCloudRenderToolbar;
        window.myCloudRenderToolbar = function() {
            const res = _origRenderToolbar.apply(this, arguments);
            const tb = document.getElementById('myCloudToolbar');
            if (
                window.ceCloudlistEnabled && tb &&
                !tb.classList.contains('ce-stacked-toolbar') &&
                typeof myCloudUserRole !== 'undefined' && myCloudUserRole === 'admin_mode' &&
                !tb.querySelector('button[data-action="admin_cloudlist"]')
            ) {
                const termBtn = tb.querySelector('button[data-action="terminal"]');
                if (termBtn) {
                    termBtn.insertAdjacentElement('afterend', ceCreateCloudlistToolbarBtn('flat'));
                    if (typeof tb.updateIndicators === 'function') setTimeout(tb.updateIndicators, 50);
                }
            }
            return res;
        };
    }

    // 3. Hook Toolbar Click Router (supports Quick Access pinning & programmatic triggers)
    if (typeof window.myCloudHandleToolbarClick === 'function' && !window._ceCloudlistClickPatched) {
        window._ceCloudlistClickPatched = true;
        const _origToolbarClick = window.myCloudHandleToolbarClick;
        window.myCloudHandleToolbarClick = function(action) {
            if (action === 'admin_cloudlist') {
                window.myCloudOpenCloudlistModal();
                return;
            }
            return _origToolbarClick.apply(this, arguments);
        };
    }

    // Pure-JS UTF-8 SHA-256 fallback (for non-HTTPS LAN environments where crypto.subtle is unavailable)
    function ceSha256Pure(str) {
        const bytes = new TextEncoder().encode(str);
        const K = [
            0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
            0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
            0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
            0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
            0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
            0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
            0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
            0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
        ];
        const H = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
        const bitLen = bytes.length * 8;
        const padLen = ((bytes.length + 9 + 63) & ~63);
        const buf = new Uint8Array(padLen);
        buf.set(bytes);
        buf[bytes.length] = 0x80;
        const dv = new DataView(buf.buffer);
        dv.setUint32(padLen - 8, Math.floor(bitLen / 0x100000000), false);
        dv.setUint32(padLen - 4, bitLen >>> 0, false);

        const w = new Int32Array(64);
        for (let off = 0; off < padLen; off += 64) {
            for (let i = 0; i < 16; i++) w[i] = dv.getInt32(off + i * 4, false);
            for (let i = 16; i < 64; i++) {
                const s0 = ((w[i-15] >>> 7) | (w[i-15] << 25)) ^ ((w[i-15] >>> 18) | (w[i-15] << 14)) ^ (w[i-15] >>> 3);
                const s1 = ((w[i-2] >>> 17) | (w[i-2] << 15)) ^ ((w[i-2] >>> 19) | (w[i-2] << 13)) ^ (w[i-2] >>> 10);
                w[i] = (w[i-16] + s0 + w[i-7] + s1) | 0;
            }
            let a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
            for (let i = 0; i < 64; i++) {
                const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
                const ch = (e & f) ^ (~e & g);
                const t1 = (h + S1 + ch + K[i] + w[i]) | 0;
                const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
                const maj = (a & b) ^ (a & c) ^ (b & c);
                const t2 = (S0 + maj) | 0;
                h = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
            }
            H[0] = (H[0]+a)|0; H[1] = (H[1]+b)|0; H[2] = (H[2]+c)|0; H[3] = (H[3]+d)|0;
            H[4] = (H[4]+e)|0; H[5] = (H[5]+f)|0; H[6] = (H[6]+g)|0; H[7] = (H[7]+h)|0;
        }
        return H.map(v => (v >>> 0).toString(16).padStart(8, '0')).join('');
    }

    async function ceSha256Hex(str) {
        if (window.crypto && window.crypto.subtle) {
            try {
                const buf = await window.crypto.subtle.digest('SHA-256', new TextEncoder().encode(str));
                return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
            } catch (e) {}
        }
        return ceSha256Pure(str);
    }

    function ceValidateCloudKey(raw) {
        const s = String(raw || '').trim();
        if (!s) return '';
        const m = s.match(/^([^@\s\/\\]+)@([^:\s\/\\]+):([1-9]\d{0,4})(?:\/.*)?$/);
        if (!m) return '';
        const port = parseInt(m[3], 10);
        if (port < 1 || port > 65535) return '';
        return s;
    }

    async function ceCloudlistApi(clAction, extraParams) {
        const fd = new URLSearchParams();
        fd.append('myCloud_action', 'poll_hash');
        fd.append('myCloud_key', myCloudState.key);
        fd.append('myCloud_token', typeof myCloudCsrfToken !== 'undefined' ? myCloudCsrfToken : '');
        fd.append('cloudlist_action', clAction);
        fd.append('cloudlist_nonce', window.ceCloudlistNonce || '');
        if (extraParams) {
            for (const k in extraParams) {
                if (Object.prototype.hasOwnProperty.call(extraParams, k)) fd.append(k, extraParams[k]);
            }
        }
        const resp = await window.fetch('', { method: 'POST', body: fd });
        const data = await resp.json();
        if (data && data.cloudlist_nonce) window.ceCloudlistNonce = data.cloudlist_nonce;
        return data;
    }

    window.myCloudOpenCloudlistModal = function() {
        if (!window.ceCloudlistEnabled) return;
        const L = typeof myCloud_LANG !== 'undefined' ? myCloud_LANG : {};
        const overlay = document.getElementById('myCloudModalOverlay');
        const modal = document.getElementById('myCloudModal');
        if (!overlay || !modal) return;

        if (typeof myCloudResetModal === 'function') myCloudResetModal();
        overlay.style.display = 'flex';
        overlay.style.zIndex = '16000';
        modal.className = 'myCloudModal';
        modal.style.width = '760px';
        modal.style.maxWidth = '95vw';
        modal.style.maxHeight = '88vh';
        modal.style.display = 'flex';
        modal.style.flexDirection = 'column';

        modal.innerHTML =
            '<div class="myCloudModalHeader" style="justify-content:space-between; align-items:center;">' +
                '<span style="display:flex; align-items:center; gap:8px;">' +
                    '<span class="myCloudIcon" style="width:18px;height:18px;">' + CL_ICON + '</span>' +
                    '<span>' + ceEscHtml(L.am_cloudlist_title || 'SFTP Auto-Login Cloudlist') + '</span>' +
                    '<span id="ceClStatusBadge" style="font-size:11px; font-weight:500; padding:2px 8px; border-radius:10px; background:var(--gray-20); color:var(--text-secondary);">Loading...</span>' +
                '</span>' +
                '<span class="myCloudClose" onclick="myCloudCloseModal()" style="cursor:pointer; font-size:18px;">✕</span>' +
            '</div>' +
            '<div class="myCloudModalBody" id="ceClBody" style="padding:16px 20px; overflow-y:auto; flex:1; min-height:220px;">' +
                '<div style="display:flex; justify-content:center; padding:40px;"><div class="myCloud-spinner dark"></div></div>' +
            '</div>';

        if (typeof myCloudApplyTheme === 'function') myCloudApplyTheme();

        const loadAndRender = async () => {
            const body = document.getElementById('ceClBody');
            const badge = document.getElementById('ceClStatusBadge');
            if (!body) return;
            try {
                const res = await ceCloudlistApi('list');
                if (!res || res.status !== 'OK') {
                    body.innerHTML = '<div style="color:var(--danger); padding:16px;">' + ceEscHtml((res && res.msg) || 'Failed to load cloudlist.') + '</div>';
                    if (badge) badge.textContent = 'Error';
                    return;
                }

                const writable = !!res.writable;
                const entries = Array.isArray(res.entries) ? res.entries : [];
                const myTabs = Array.isArray(res.my_tabs) ? res.my_tabs : [];

                if (badge) {
                    if (!writable) {
                        badge.textContent = ceEscHtml(res.file_label) + ' (Read-Only)';
                        badge.style.background = 'rgba(232,17,35,0.14)';
                        badge.style.color = 'var(--danger)';
                    } else if (!res.exists) {
                        badge.textContent = ceEscHtml(res.file_label) + ' (New File)';
                        badge.style.background = 'rgba(0,120,212,0.14)';
                        badge.style.color = 'var(--accent-primary)';
                    } else {
                        badge.textContent = ceEscHtml(res.file_label);
                        badge.style.background = 'rgba(16,124,16,0.14)';
                        badge.style.color = 'var(--success)';
                    }
                }

                const encCount = entries.filter(e => e.status === 'encrypted').length;
                const legCount = entries.filter(e => e.status === 'legacy').length;

                const tabOptions = myTabs.map(t =>
                    '<option value="' + ceEscHtml(t.canonical) + '"' + (t.canonical === res.active_key ? ' selected' : '') + '>' +
                        ceEscHtml(t.tab + ' (' + t.canonical + ')') +
                    '</option>'
                ).join('');

                const honeypot =
                    '<div style="position:absolute; left:-9999px; top:-9999px; opacity:0; height:0; width:0; overflow:hidden;" aria-hidden="true">' +
                        '<input type="text" name="fake_cl_u" autocomplete="username" tabindex="-1">' +
                        '<input type="password" name="fake_cl_p" autocomplete="current-password" tabindex="-1">' +
                    '</div>';

                let html =
                    '<div style="font-size:12.5px; color:var(--text-secondary); background:var(--gray-05); border:1px solid var(--border-default); border-radius:6px; padding:10px 12px; margin-bottom:14px; line-height:1.45;">' +
                        'Cloud keys (<code>user@host:port</code>) are stored as one-way <b>SHA-256</b> hashes and used to encrypt each password with <b>AES-256-GCM</b>. ' +
                        'To modify an existing line, enter its matching cloud key to verify the hash and unlock editing.' +
                    '</div>';

                if (writable) {
                    html +=
                        '<div style="border:1px solid var(--border-default); border-radius:6px; padding:12px 14px; margin-bottom:16px; background:var(--gray-05); position:relative;">' +
                            honeypot +
                            '<div style="font-weight:600; font-size:13px; margin-bottom:10px; color:var(--text-primary);">Add Encrypted Entry</div>' +
                            (myTabs.length > 0 ?
                                '<div style="margin-bottom:8px; display:flex; align-items:center; gap:8px; flex-wrap:wrap;">' +
                                    '<label style="font-size:12px; color:var(--text-secondary);">Quick-fill my tab:</label>' +
                                    '<select id="ceClTabSelect" class="myCloudInlineInput" style="flex:1; min-width:180px; width:auto; margin:0; padding:5px 8px; font-size:13px !important;">' +
                                        '<option value="">-- Custom SSH target --</option>' + tabOptions +
                                    '</select>' +
                                '</div>' : '') +
                            '<div style="display:flex; gap:8px; flex-wrap:wrap; align-items:center;">' +
                                '<input type="text" id="ceClAddKey" class="myCloudInlineInput" placeholder="user@host:port" value="' + ceEscHtml(res.active_key || '') + '" autocomplete="off" spellcheck="false" style="flex:1.2; min-width:180px; margin:0; padding:7px 10px; font-size:14px !important;">' +
                                '<div style="position:relative; flex:1; min-width:170px; display:flex; align-items:center;">' +
                                    '<input type="password" id="ceClAddPwd" class="myCloudInlineInput" placeholder="SSH Password..." autocomplete="new-password one-time-code" data-lpignore="true" style="width:100%; margin:0; padding:7px 32px 7px 10px; font-size:14px !important;">' +
                                    '<button type="button" id="ceClAddToggle" tabindex="-1" title="Show/Hide" style="position:absolute; inset-inline-end:6px; background:none; border:none; cursor:pointer; color:var(--text-secondary); padding:2px;">👁</button>' +
                                '</div>' +
                                '<button type="button" id="ceClAddBtn" style="background:var(--accent-primary); color:#fff; border:none; border-radius:4px; padding:8px 14px; font-weight:500; cursor:pointer; white-space:nowrap;">+ Add &amp; Encrypt</button>' +
                            '</div>' +
                            '<div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px; margin-top:8px;">' +
                                '<label style="font-size:12px; color:var(--text-secondary); display:inline-flex; align-items:center; gap:6px; cursor:pointer;">' +
                                    '<input type="checkbox" id="ceClAddTest" class="myCloudCheckbox" style="margin:0;"> Verify SSH login before saving' +
                                '</label>' +
                                '<span id="ceClAddPreview" style="font-size:11px; font-family:monospace; color:var(--text-secondary);"></span>' +
                            '</div>' +
                            '<div id="ceClAddMsg" style="font-size:12px; margin-top:6px; min-height:16px;"></div>' +
                        '</div>';
                }

                html +=
                    '<div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px;">' +
                        '<span style="font-weight:600; font-size:13px; color:var(--text-primary);">Stored Entries (' + entries.length + ')</span>' +
                        '<span style="font-size:12px; color:var(--text-secondary);">' + encCount + ' encrypted' + (legCount > 0 ? ' · <span style="color:#d83b01; font-weight:600;">' + legCount + ' legacy plaintext</span>' : '') + '</span>' +
                    '</div>' +
                    '<div id="ceClRows" style="display:flex; flex-direction:column; gap:10px;">';

                if (entries.length === 0) {
                    html += '<div style="text-align:center; padding:26px 12px; color:var(--text-secondary); border:1px dashed var(--border-default); border-radius:6px;">No entries stored yet.</div>';
                } else {
                    entries.forEach((entry, i) => {
                        const shortHash = entry.hash ? (entry.hash.slice(0, 12) + '…' + entry.hash.slice(-8)) : 'Malformed line #' + entry.idx;
                        const statusPill = entry.status === 'encrypted'
                            ? '<span style="font-size:11px; padding:2px 7px; border-radius:10px; background:rgba(16,124,16,0.14); color:var(--success); font-weight:600;">🔒 AES-256-GCM</span>'
                            : (entry.status === 'legacy'
                                ? '<span style="font-size:11px; padding:2px 7px; border-radius:10px; background:rgba(216,59,1,0.15); color:#d83b01; font-weight:600;">  Legacy Plaintext</span>'
                                : '<span style="font-size:11px; padding:2px 7px; border-radius:10px; background:rgba(232,17,35,0.15); color:var(--danger); font-weight:600;">Invalid Line</span>');

                        const matchPill = entry.matched_tab
                            ? '<span style="font-size:11px; padding:2px 7px; border-radius:10px; background:rgba(0,120,212,0.12); color:var(--accent-primary);">Tab: ' + ceEscHtml(entry.matched_tab) + '</span>'
                            : '';

                        html +=
                            '<div class="ce-cl-row" data-hash="' + ceEscHtml(entry.hash) + '" data-status="' + ceEscHtml(entry.status) + '" style="border:1px solid var(--border-default); border-radius:6px; padding:10px 12px; background:var(--gray-00);">' +
                                '<div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap; margin-bottom:' + (writable && entry.hash ? '8px' : '0') + ';">' +
                                    '<code title="' + ceEscHtml(entry.hash) + '" style="font-size:12px; background:var(--gray-10); padding:2px 6px; border-radius:4px; color:var(--text-primary);">' + ceEscHtml(shortHash) + '</code>' +
                                    statusPill + matchPill +
                                    '<div style="flex:1;"></div>' +
                                    (writable && entry.matched_key ? '<button type="button" class="ce-cl-autofill" data-key="' + ceEscHtml(entry.matched_key) + '" style="font-size:11px; padding:3px 8px; border-radius:4px; cursor:pointer;">Fill My Key</button>' : '') +
                                    (writable && entry.hash ? '<button type="button" class="ce-cl-del" style="font-size:11px; padding:3px 9px; border-radius:4px; color:var(--danger); border-color:var(--danger); cursor:pointer;">Delete</button>' : '') +
                                '</div>' +
                                (writable && entry.hash ? (
                                    '<div style="display:flex; gap:8px; align-items:center; flex-wrap:wrap;">' +
                                        '<input type="text" class="myCloudInlineInput ce-cl-verify-key" placeholder="Enter matching cloud key (user@host:port) to unlock..." autocomplete="off" spellcheck="false" style="flex:1; min-width:220px; margin:0; padding:6px 9px; font-size:13px !important;">' +
                                        '<span class="ce-cl-verify-badge" style="font-size:12px; min-width:86px; text-align:center; color:var(--text-secondary);">🔒 Locked</span>' +
                                    '</div>' +
                                    '<div class="ce-cl-edit-box" style="display:none; margin-top:8px; padding-top:8px; border-top:1px dashed var(--border-default);">' +
                                        '<div style="display:flex; gap:8px; align-items:center; flex-wrap:wrap;">' +
                                            '<div style="position:relative; flex:1; min-width:180px; display:flex; align-items:center;">' +
                                                '<input type="password" class="myCloudInlineInput ce-cl-new-pwd" placeholder="New SSH password..." autocomplete="new-password one-time-code" data-lpignore="true" style="width:100%; margin:0; padding:6px 32px 6px 9px; font-size:13px !important;">' +
                                                '<button type="button" class="ce-cl-pwd-toggle" tabindex="-1" title="Show/Hide" style="position:absolute; inset-inline-end:6px; background:none; border:none; cursor:pointer; color:var(--text-secondary); padding:2px;">👁</button>' +
                                            '</div>' +
                                            '<label style="font-size:11.5px; color:var(--text-secondary); display:inline-flex; align-items:center; gap:4px; cursor:pointer;">' +
                                                '<input type="checkbox" class="myCloudCheckbox ce-cl-test-cb" style="margin:0;"> Test SSH' +
                                            '</label>' +
                                            '<button type="button" class="ce-cl-save-btn" style="background:var(--accent-primary); color:#fff; border:none; border-radius:4px; padding:6px 12px; font-size:12px; cursor:pointer;">Save Password</button>' +
                                            (entry.status === 'legacy' ? '<button type="button" class="ce-cl-migrate-btn" style="background:var(--success); color:#fff; border:none; border-radius:4px; padding:6px 12px; font-size:12px; cursor:pointer;">Encrypt Existing</button>' : '') +
                                        '</div>' +
                                        '<div class="ce-cl-row-msg" style="font-size:11.5px; margin-top:5px;"></div>' +
                                    '</div>'
                                ) : '') +
                            '</div>';
                    });
                }

                html +=
                    '</div>' +
                    '<div class="myCloudButtons" style="justify-content:space-between; margin-top:16px;">' +
                        '<button type="button" id="ceClRefreshBtn">' + ceEscHtml(L.refresh || 'Refresh') + '</button>' +
                        '<button type="button" onclick="myCloudCloseModal()">' + ceEscHtml(L.close || 'Close') + '</button>' +
                    '</div>';

                body.innerHTML = html;
                if (typeof myCloudApplyTheme === 'function') myCloudApplyTheme();

                // --- Bind Add Form ---
                const addKeyEl = document.getElementById('ceClAddKey');
                const addPwdEl = document.getElementById('ceClAddPwd');
                const addPrevEl = document.getElementById('ceClAddPreview');
                const addMsgEl = document.getElementById('ceClAddMsg');
                const addBtn = document.getElementById('ceClAddBtn');
                const tabSel = document.getElementById('ceClTabSelect');
                const addTog = document.getElementById('ceClAddToggle');

                const updateAddPreview = () => {
                    if (!addKeyEl || !addPrevEl) return;
                    const valid = ceValidateCloudKey(addKeyEl.value);
                    addPrevEl.textContent = valid ? ('Key: ' + valid) : (addKeyEl.value.trim() ? 'Invalid format (port is mandatory: user@host:port)' : '');
                    addPrevEl.style.color = valid ? 'var(--text-secondary)' : 'var(--danger)';
                };
                if (addKeyEl) {
                    addKeyEl.oninput = updateAddPreview;
                    updateAddPreview();
                }
                if (tabSel && addKeyEl) {
                    tabSel.onchange = () => { if (tabSel.value) { addKeyEl.value = tabSel.value; updateAddPreview(); } };
                }
                if (addTog && addPwdEl) {
                    addTog.onclick = () => { addPwdEl.type = addPwdEl.type === 'password' ? 'text' : 'password'; };
                }

                const submitAdd = async (overwriteFlag) => {
                    const k = (addKeyEl ? addKeyEl.value : '').trim();
                    const p = addPwdEl ? addPwdEl.value : '';
                    const test = document.getElementById('ceClAddTest') && document.getElementById('ceClAddTest').checked ? '1' : '0';
                    if (!ceValidateCloudKey(k) || !p) {
                        if (addMsgEl) { addMsgEl.style.color = 'var(--danger)'; addMsgEl.textContent = 'Enter a valid cloud key with explicit port (user@host:port) and password.'; }
                        return;
                    }
                    addBtn.disabled = true;
                    if (addMsgEl) { addMsgEl.style.color = 'var(--text-secondary)'; addMsgEl.textContent = test === '1' ? 'Testing SSH & encrypting...' : 'Encrypting & saving...'; }
                    try {
                        const r = await ceCloudlistApi('add', { cloud_key: k, password: p, test_login: test, overwrite: overwriteFlag ? '1' : '0' });
                        if (r.status === 'OK') {
                            if (addPwdEl) addPwdEl.value = '';
                            if (typeof myCloudNotify === 'function') myCloudNotify('Encrypted entry saved.');
                            await loadAndRender();
                        } else if (r.status === 'EXISTS' && !overwriteFlag) {
                            addBtn.disabled = false;
                            if (addMsgEl) { addMsgEl.style.color = '#d83b01'; addMsgEl.textContent = r.msg || 'Entry already exists.'; }
                            if (typeof myCloudShowAlert === 'function') {
                                myCloudShowAlert('Overwrite Entry?', 'An entry for this cloud key already exists. Replace its encrypted password?', () => submitAdd(true));
                            }
                        } else {
                            addBtn.disabled = false;
                            if (addMsgEl) { addMsgEl.style.color = 'var(--danger)'; addMsgEl.textContent = r.msg || 'Failed to save entry.'; }
                        }
                    } catch (e) {
                        addBtn.disabled = false;
                        if (addMsgEl) { addMsgEl.style.color = 'var(--danger)'; addMsgEl.textContent = 'Network error.'; }
                    }
                };
                if (addBtn) addBtn.onclick = () => submitAdd(false);

                // --- Bind Per-Row Verification & Edit Workaround ---
                body.querySelectorAll('.ce-cl-row').forEach(row => {
                    const targetHash = row.dataset.hash;
                    const verifyInput = row.querySelector('.ce-cl-verify-key');
                    const verifyBadge = row.querySelector('.ce-cl-verify-badge');
                    const editBox = row.querySelector('.ce-cl-edit-box');
                    const newPwdEl = row.querySelector('.ce-cl-new-pwd');
                    const pwdToggle = row.querySelector('.ce-cl-pwd-toggle');
                    const testCb = row.querySelector('.ce-cl-test-cb');
                    const saveBtn = row.querySelector('.ce-cl-save-btn');
                    const migrateBtn = row.querySelector('.ce-cl-migrate-btn');
                    const rowMsg = row.querySelector('.ce-cl-row-msg');
                    const delBtn = row.querySelector('.ce-cl-del');
                    const fillBtn = row.querySelector('.ce-cl-autofill');

                    let verifiedKey = null;

                    const checkMatch = async () => {
                        if (!verifyInput || !targetHash) return;
                        const raw = verifyInput.value.trim();
                        verifiedKey = null;
                        if (!raw) {
                            verifyBadge.textContent = '🔒 Locked';
                            verifyBadge.style.color = 'var(--text-secondary)';
                            if (editBox) editBox.style.display = 'none';
                            return;
                        }
                        const validKey = ceValidateCloudKey(raw);
                        if (!validKey) {
                            verifyBadge.textContent = '✗ Port required';
                            verifyBadge.style.color = 'var(--danger)';
                            verifyBadge.style.fontWeight = '500';
                            if (editBox) editBox.style.display = 'none';
                            return;
                        }
                        const hRaw = await ceSha256Hex(validKey);
                        if (hRaw === targetHash) {
                            verifiedKey = validKey;
                        }
                        if (verifiedKey) {
                            verifyBadge.textContent = '✓ Verified';
                            verifyBadge.style.color = 'var(--success)';
                            verifyBadge.style.fontWeight = '600';
                            if (editBox) editBox.style.display = 'block';
                        } else {
                            verifyBadge.textContent = '✗ No Match';
                            verifyBadge.style.color = 'var(--danger)';
                            verifyBadge.style.fontWeight = '500';
                            if (editBox) editBox.style.display = 'none';
                        }
                    };

                    if (verifyInput) verifyInput.oninput = checkMatch;
                    if (fillBtn && verifyInput) {
                        fillBtn.onclick = () => { verifyInput.value = fillBtn.dataset.key || ''; checkMatch(); };
                    }
                    if (pwdToggle && newPwdEl) {
                        pwdToggle.onclick = () => { newPwdEl.type = newPwdEl.type === 'password' ? 'text' : 'password'; };
                    }
                    if (saveBtn) {
                        saveBtn.onclick = async () => {
                            if (!verifiedKey) return;
                            const np = newPwdEl ? newPwdEl.value : '';
                            if (!np) {
                                if (rowMsg) { rowMsg.style.color = 'var(--danger)'; rowMsg.textContent = 'Enter a new password.'; }
                                return;
                            }
                            saveBtn.disabled = true;
                            if (rowMsg) { rowMsg.style.color = 'var(--text-secondary)'; rowMsg.textContent = 'Encrypting & updating...'; }
                            try {
                                const r = await ceCloudlistApi('update', {
                                    target_hash: targetHash,
                                    cloud_key: verifiedKey,
                                    password: np,
                                    test_login: (testCb && testCb.checked) ? '1' : '0'
                                });
                                if (r.status === 'OK') {
                                    if (typeof myCloudNotify === 'function') myCloudNotify('Encrypted password updated.');
                                    await loadAndRender();
                                } else {
                                    saveBtn.disabled = false;
                                    if (rowMsg) { rowMsg.style.color = 'var(--danger)'; rowMsg.textContent = r.msg || 'Update failed.'; }
                                }
                            } catch (e) {
                                saveBtn.disabled = false;
                                if (rowMsg) { rowMsg.style.color = 'var(--danger)'; rowMsg.textContent = 'Network error.'; }
                            }
                        };
                    }
                    if (migrateBtn) {
                        migrateBtn.onclick = async () => {
                            if (!verifiedKey) return;
                            migrateBtn.disabled = true;
                            if (rowMsg) { rowMsg.style.color = 'var(--text-secondary)'; rowMsg.textContent = 'Encrypting existing entry...'; }
                            try {
                                const r = await ceCloudlistApi('migrate', { target_hash: targetHash, cloud_key: verifiedKey });
                                if (r.status === 'OK') {
                                    if (typeof myCloudNotify === 'function') myCloudNotify('Legacy entry migrated to AES-256-GCM.');
                                    await loadAndRender();
                                } else {
                                    migrateBtn.disabled = false;
                                    if (rowMsg) { rowMsg.style.color = 'var(--danger)'; rowMsg.textContent = r.msg || 'Migration failed.'; }
                                }
                            } catch (e) {
                                migrateBtn.disabled = false;
                                if (rowMsg) { rowMsg.style.color = 'var(--danger)'; rowMsg.textContent = 'Network error.'; }
                            }
                        };
                    }
                    if (delBtn) {
                        delBtn.onclick = () => {
                            const doDel = async () => {
                                delBtn.disabled = true;
                                try {
                                    const r = await ceCloudlistApi('delete', { target_hash: targetHash });
                                    if (r.status === 'OK') {
                                        if (typeof myCloudNotify === 'function') myCloudNotify('Entry removed.');
                                        await loadAndRender();
                                    } else {
                                        delBtn.disabled = false;
                                        if (typeof myCloudShowAlert === 'function') myCloudShowAlert('Error', r.msg || 'Delete failed.');
                                    }
                                } catch (e) { delBtn.disabled = false; }
                            };
                            if (typeof myCloudShowAlert === 'function') {
                                myCloudShowAlert('Delete Cloudlist Entry', 'Remove entry <code>' + ceEscHtml(targetHash.slice(0, 16)) + '…</code> from the auto-login file?', doDel);
                            } else {
                                doDel();
                            }
                        };
                    }
                });

                const refBtn = document.getElementById('ceClRefreshBtn');
                if (refBtn) refBtn.onclick = loadAndRender;
            } catch (err) {
                body.innerHTML = '<div style="color:var(--danger); padding:16px;">Network error while loading cloudlist.</div>';
            }
        };

        loadAndRender();
    };
})();

<?php endif; ?>