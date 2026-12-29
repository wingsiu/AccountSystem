import React, { useEffect, useMemo, useState } from 'react';
import './App.css';
import { authService, accountService, transactionService } from './services';
import { clearAuthToken, setAuthToken } from './services/apiClient';
import TransactionsPage from './pages/transactions/transactions';
import ReportsPage from './pages/reports/reports';
import IncomePage from './pages/income/income';
import BillingPage from './pages/billing/billing';
import StudentsPage from './pages/students/students';
import ClassesPage from './pages/classes/classes';
import SendInvoicesPage from './pages/send-invoices/send-invoices';
import PaymentsPage from './pages/payments/payments';
import PaymentPrintPage from './pages/payment-print/payment-print';
import ReceiptBackfillPage from './pages/receipt-backfill/receipt-backfill';

const TOP_SECTIONS = [
  {
    key: 'account',
    title: 'Account System',
    subtitle: '會計系統 — 總帳、報表、帳戶',
    description: 'Ledger, bank transactions, financial reports, and chart of accounts.',
  },
  {
    key: 'admin',
    title: 'Admin',
    subtitle: '行政 — 學生、課堂、學費 (原 ark)',
    description: 'School admin: students, classes, billing — migrated from legacy ark.',
  },
];

const MENU_BY_SECTION = {
  account: [
    { key: 'transactions', title: 'Transactions', subtitle: '交易查看、編輯、輸入、導入' },
    { key: 'reports', title: 'Reports', subtitle: '試算表、損益、資產負債表' },
    { key: 'accounts', title: 'Accounts', subtitle: '帳戶主檔查看與編輯' },
    { key: 'income', title: 'Income (4100)', subtitle: '收入分錄連結學生交易' },
  ],
  admin: [
    { key: 'billing', title: 'Student Billing', subtitle: '學費發票 — 批量預覽與建立', ready: true },
    { key: 'send-invoices', title: 'Send Invoices', subtitle: 'WhatsApp 發送學費發票', ready: true },
    { key: 'students', title: 'Students', subtitle: '學生資料、WhatsApp 通訊錄', ready: true },
    { key: 'classes', title: 'Classes & Lessons', subtitle: '班級、課堂 (ark)', ready: true },
    { key: 'timetable', title: 'Timetable', subtitle: '時間表 (ark)', ready: false },
    { key: 'payments', title: 'Payments', subtitle: '收款狀態、支票 (ark)', ready: true },
    { key: 'payment-print', title: 'Print receipts', subtitle: 'R 序 + 家長照片 A5', ready: true },
    { key: 'receipt-backfill', title: 'Receipt Backfill', subtitle: 'OCR 配對收款截圖', ready: true },
  ],
};

const DEFAULT_MENU = {
  account: 'transactions',
  admin: 'billing',
};

const pickField = (row, camelKey, snakeKey) => row?.[camelKey] ?? row?.[snakeKey] ?? '';

const parseNullableInt = (value) => {
  if (value === '' || value === null || value === undefined) {
    return null;
  }
  const parsed = Number.parseInt(value, 10);
  return Number.isNaN(parsed) ? null : parsed;
};

function App() {
  const [form, setForm] = useState({ username: '', password: '' });
  const [auth, setAuth] = useState(() => {
    const token = localStorage.getItem('authToken') || localStorage.getItem('token');
    const username = localStorage.getItem('demoUsername') || '';
    const role = localStorage.getItem('demoRole') || '';
    return { token, username, role };
  });
  const [accounts, setAccounts] = useState([]);
  const [authLoading, setAuthLoading] = useState(false);
  const [dataLoading, setDataLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [topSection, setTopSection] = useState('account');
  const [activeMenu, setActiveMenu] = useState('transactions');
  const [query, setQuery] = useState('');
  const [selectedAccount, setSelectedAccount] = useState(null);
  const [accountTransactions, setAccountTransactions] = useState([]);
  const [txLoading, setTxLoading] = useState(false);
  const [editingId, setEditingId] = useState(null);
  const [editingForm, setEditingForm] = useState({ accName: '', accType: '', opposite: '', itemChi: '', bC: '' });
  const [savingId, setSavingId] = useState(null);

  const isLoggedIn = Boolean(auth.token);

  // Sync UI with axios interceptor logout (401) and multi-tab logouts.
  useEffect(() => {
    const onForcedLogout = () => {
      setAuth({ token: '', username: '', role: '' });
    };
    const onStorage = (e) => {
      if (e?.key === 'authToken' || e?.key === 'token') {
        const token = localStorage.getItem('authToken') || localStorage.getItem('token') || '';
        if (!token) onForcedLogout();
      }
    };
    window.addEventListener('auth:logout', onForcedLogout);
    window.addEventListener('storage', onStorage);
    return () => {
      window.removeEventListener('auth:logout', onForcedLogout);
      window.removeEventListener('storage', onStorage);
    };
  }, []);

  // If user logs out (token removed) while on a deep page, force UI back to login cleanly.
  useEffect(() => {
    if (!isLoggedIn) {
      setTopSection('account');
      setActiveMenu('transactions');
      setSelectedAccount(null);
      setAccountTransactions([]);
      setEditingId(null);
      setError('');
      setNotice('');
    }
  }, [isLoggedIn]);

  const filteredAccounts = useMemo(() => {
    const keyword = query.trim().toLowerCase();
    if (!keyword) {
      return accounts;
    }
    return accounts.filter((row) => {
      const id = String(row.id ?? '');
      const accName = String(pickField(row, 'accName', 'acc_name') || '').toLowerCase();
      const itemChi = String(pickField(row, 'itemChi', 'item_chi') || '').toLowerCase();
      return id.includes(keyword) || accName.includes(keyword) || itemChi.includes(keyword);
    });
  }, [accounts, query]);

  const loadAccountTransactions = async (accountId) => {
    if (!accountId) {
      setAccountTransactions([]);
      return;
    }
    setTxLoading(true);
    try {
      const txRes = await transactionService.listTransactions({ accountId });
      setAccountTransactions(Array.isArray(txRes.data) ? txRes.data : []);
    } catch (err) {
      const message = err?.response?.data?.reason || err?.message || 'Failed to load account transactions';
      setError(message);
      setAccountTransactions([]);
    } finally {
      setTxLoading(false);
    }
  };

  const loadAccounts = async () => {
    setDataLoading(true);
    setError('');
    setNotice('');
    try {
      const accountRes = await accountService.listAccounts();
      setAccounts(Array.isArray(accountRes.data) ? accountRes.data : []);
    } catch (err) {
      const message = err?.response?.data?.reason || err?.message || 'Failed to load accounts';
      setError(message);
    } finally {
      setDataLoading(false);
    }
  };

  useEffect(() => {
    if (isLoggedIn) {
      loadAccounts();
    }
  }, [isLoggedIn]);

  const onLogin = async (e) => {
    e.preventDefault();
    setAuthLoading(true);
    setError('');
    setNotice('');
    try {
      const response = await authService.login({
        username: form.username,
        password: form.password,
      });
      const payload = response.data || {};
      if (!payload.token) {
        throw new Error('Login succeeded but token is missing');
      }
      setAuthToken(payload.token);
      localStorage.setItem('demoUsername', payload.username || form.username);
      localStorage.setItem('demoRole', payload.role || 'unknown');
      setAuth({
        token: payload.token,
        username: payload.username || form.username,
        role: payload.role || 'unknown',
      });
      setForm((prev) => ({ ...prev, password: '' }));
      setNotice('Signed in successfully.');
    } catch (err) {
      const message = err?.response?.data?.reason || err?.message || 'Login failed';
      setError(message);
    } finally {
      setAuthLoading(false);
    }
  };

  const onLogout = () => {
    clearAuthToken();
    localStorage.removeItem('demoUsername');
    localStorage.removeItem('demoRole');
    setAuth({ token: '', username: '', role: '' });
    setAccounts([]);
    setError('');
    setNotice('');
    setForm({ username: '', password: '' });
    setQuery('');
    setEditingId(null);
    setTopSection('account');
    setActiveMenu('transactions');
    setSelectedAccount(null);
    setAccountTransactions([]);
  };

  const startEdit = (row) => {
    setEditingId(row.id);
    setEditingForm({
      accName: pickField(row, 'accName', 'acc_name') || '',
      itemChi: pickField(row, 'itemChi', 'item_chi') || '',
      accType: String(pickField(row, 'accType', 'acc_type') ?? ''),
      opposite: String(pickField(row, 'opposite', 'opposite') ?? ''),
      bC: String(pickField(row, 'bC', 'b_c') ?? ''),
    });
    setNotice('');
    setError('');
  };

  const cancelEdit = () => {
    setEditingId(null);
    setEditingForm({ accName: '', accType: '', opposite: '', itemChi: '', bC: '' });
  };

  const saveEdit = async (id) => {
    setSavingId(id);
    setError('');
    setNotice('');
    try {
      const payload = {
        acc_name: editingForm.accName,
        item_chi: editingForm.itemChi,
        acc_type: parseNullableInt(editingForm.accType),
        opposite: parseNullableInt(editingForm.opposite),
        b_c: parseNullableInt(editingForm.bC),
      };

      await accountService.updateAccount(id, payload);

      setAccounts((prev) => prev.map((row) => {
        if (row.id !== id) {
          return row;
        }
        return {
          ...row,
          accName: editingForm.accName,
          itemChi: editingForm.itemChi,
          accType: parseNullableInt(editingForm.accType),
          opposite: parseNullableInt(editingForm.opposite),
          bC: parseNullableInt(editingForm.bC),
        };
      }));

      setNotice(`Account ${id} updated.`);
      if (selectedAccount?.id === id) {
        loadAccountTransactions(id);
      }
      cancelEdit();
    } catch (err) {
      const message = err?.response?.data?.reason || err?.message || 'Failed to update account';
      setError(message);
    } finally {
      setSavingId(null);
    }
  };

  const openAccountTransactions = (row) => {
    setSelectedAccount(row);
    loadAccountTransactions(row.id);
  };

  const renderAccountsModule = () => (
    <section className="card accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Edit / View Accounts</h2>
          <p>Search, inspect, and edit account master data.</p>
        </div>
        <div className="workspace-tools">
          <input
            className="search-input"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search by ID / Account Name / Item"
          />
          <button className="refresh-btn" onClick={loadAccounts} disabled={dataLoading}>
            {dataLoading ? 'Refreshing...' : 'Refresh'}
          </button>
        </div>
      </div>

      <div className="status-note">
        <span>Total: {filteredAccounts.length}</span>
        {notice && <span className="success-text">{notice}</span>}
        {error && <span className="error-text inline-error">{error}</span>}
      </div>

      <div className="table-wrap">
        <table>
          <thead>
            <tr>
              <th>ID</th>
              <th>Account Name</th>
              <th>Item (Chinese)</th>
              <th>Type</th>
              <th>Opposite</th>
              <th>B/C</th>
              <th>Action</th>
            </tr>
          </thead>
          <tbody>
            {filteredAccounts.map((row) => {
              const isEditing = editingId === row.id;
              return (
                <tr
                  key={row.id}
                  className={!isEditing ? 'clickable-row' : ''}
                  onClick={!isEditing ? () => openAccountTransactions(row) : undefined}
                >
                  <td>{row.id}</td>
                  <td>
                    {isEditing ? (
                      <input value={editingForm.accName} onChange={(e) => setEditingForm((prev) => ({ ...prev, accName: e.target.value }))} />
                    ) : (
                      pickField(row, 'accName', 'acc_name') || '-'
                    )}
                  </td>
                  <td>
                    {isEditing ? (
                      <input value={editingForm.itemChi} onChange={(e) => setEditingForm((prev) => ({ ...prev, itemChi: e.target.value }))} />
                    ) : (
                      pickField(row, 'itemChi', 'item_chi') || '-'
                    )}
                  </td>
                  <td>
                    {isEditing ? (
                      <input value={editingForm.accType} onChange={(e) => setEditingForm((prev) => ({ ...prev, accType: e.target.value }))} />
                    ) : (
                      pickField(row, 'accType', 'acc_type') ?? '-'
                    )}
                  </td>
                  <td>
                    {isEditing ? (
                      <input value={editingForm.opposite} onChange={(e) => setEditingForm((prev) => ({ ...prev, opposite: e.target.value }))} />
                    ) : (
                      pickField(row, 'opposite', 'opposite') ?? '-'
                    )}
                  </td>
                  <td>
                    {isEditing ? (
                      <input value={editingForm.bC} onChange={(e) => setEditingForm((prev) => ({ ...prev, bC: e.target.value }))} />
                    ) : (
                      pickField(row, 'bC', 'b_c') ?? '-'
                    )}
                  </td>
                  <td className="action-cell">
                    {isEditing ? (
                      <>
                        <button className="row-btn" onClick={() => saveEdit(row.id)} disabled={savingId === row.id}>
                          {savingId === row.id ? 'Saving...' : 'Save'}
                        </button>
                        <button className="row-btn secondary" onClick={cancelEdit} disabled={savingId === row.id}>Cancel</button>
                      </>
                    ) : (
                      <>
                        <button
                          className="row-btn"
                          onClick={(e) => {
                            e.stopPropagation();
                            openAccountTransactions(row);
                          }}
                        >
                          View Tx
                        </button>
                        <button
                          className="row-btn secondary"
                          onClick={(e) => {
                            e.stopPropagation();
                            startEdit(row);
                          }}
                        >
                          Edit
                        </button>
                      </>
                    )}
                  </td>
                </tr>
              );
            })}
            {filteredAccounts.length === 0 && (
              <tr><td colSpan="7">No account data</td></tr>
            )}
          </tbody>
        </table>
      </div>

      <div className="card tx-panel">
        <h3>
          {selectedAccount
            ? `Transactions for Account ${selectedAccount.id} - ${pickField(selectedAccount, 'accName', 'acc_name') || '-'}`
            : 'Transactions for selected account'}
        </h3>
        {selectedAccount ? (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>ID</th>
                  <th>Date</th>
                  <th>Ref No</th>
                  <th>Debit</th>
                  <th>Credit</th>
                  <th>Balance</th>
                </tr>
              </thead>
              <tbody>
                {accountTransactions.map((tx) => (
                  <tr key={tx.id}>
                    <td>{tx.id}</td>
                    <td>{tx.date ? String(tx.date).slice(0, 10) : '-'}</td>
                    <td>{tx.refNo || tx.ref_no || '-'}</td>
                    <td>{tx.drAmount ?? tx.dr_amount ?? '-'}</td>
                    <td>{tx.crAmount ?? tx.cr_amount ?? '-'}</td>
                    <td>{tx.balance ?? '-'}</td>
                  </tr>
                ))}
                {!txLoading && accountTransactions.length === 0 && (
                  <tr><td colSpan="6">No transaction data for this account</td></tr>
                )}
                {txLoading && (
                  <tr><td colSpan="6">Loading transactions...</td></tr>
                )}
              </tbody>
            </table>
          </div>
        ) : (
          <p className="hint-text">Click "View Tx" on an account row to open account transactions.</p>
        )}
      </div>
    </section>
  );

  const renderComingSoon = (title, subtitle, extra) => (
    <section className="card coming-soon">
      <h2>{title}</h2>
      <p>{subtitle}</p>
      <p>{extra || 'This module will be migrated from the legacy ark admin. Coming soon.'}</p>
    </section>
  );

  const switchTopSection = (sectionKey) => {
    setTopSection(sectionKey);
    setActiveMenu(DEFAULT_MENU[sectionKey] || MENU_BY_SECTION[sectionKey][0]?.key);
    setError('');
    setNotice('');
  };

  const sectionItems = MENU_BY_SECTION[topSection] || [];

  const renderActivePage = () => {
    switch (activeMenu) {
      case 'accounts':
        return renderAccountsModule();
      case 'transactions':
        return <TransactionsPage />;
      case 'reports':
        return <ReportsPage />;
      case 'income':
        return <IncomePage />;
      case 'billing':
        return <BillingPage />;
      case 'send-invoices':
        return <SendInvoicesPage />;
      case 'students':
        return <StudentsPage />;
      case 'classes':
        return <ClassesPage />;
      case 'timetable':
        return renderComingSoon('Timetable', '時間表', 'Replaces ark → timetable view.');
      case 'payments':
        return <PaymentsPage />;
      case 'payment-print':
        return <PaymentPrintPage />;
      case 'receipt-backfill':
        return <ReceiptBackfillPage />;
      default:
        return null;
    }
  };

  const activeSectionMeta = TOP_SECTIONS.find((s) => s.key === topSection);

  return (
    <div className="demo-shell">
      <header className="demo-header">
        <div className="brand-block">
          <span className="brand-kicker">ARK EDUCATION SUITE</span>
          <h1>Account System & Admin</h1>
          <p>Accounting ledger and school administration in one app.</p>
        </div>
        <div className="header-actions">
          {isLoggedIn && (
            <div className="session-mini">
              <div className="session-row"><span>User</span><strong>{auth.username}</strong></div>
              <div className="session-row"><span>Role</span><strong>{auth.role}</strong></div>
              <div className="session-row"><span>Session</span><strong>Active</strong></div>
            </div>
          )}
          {isLoggedIn && (
            <button className="ghost-btn" onClick={onLogout}>Logout</button>
          )}
        </div>
      </header>

      {!isLoggedIn ? (
        <section className="card login-card">
          <h2>Sign In</h2>
          <form onSubmit={onLogin} className="login-form">
            <label>
              Username
              <input
                value={form.username}
                onChange={(e) => setForm((prev) => ({ ...prev, username: e.target.value }))}
                placeholder="e.g. alpha"
                required
              />
            </label>
            <label>
              Password
              <input
                value={form.password}
                onChange={(e) => setForm((prev) => ({ ...prev, password: e.target.value }))}
                placeholder="Your password"
                type="password"
                required
              />
            </label>
            <button type="submit" disabled={authLoading}>
              {authLoading ? 'Signing In...' : 'Sign In'}
            </button>
          </form>
          {error && <p className="error-text">{error}</p>}
        </section>
      ) : (
        <main className="demo-main">
          <section className="card top-canvas nav-canvas">
            <div className="top-section-tabs">
              {TOP_SECTIONS.map((section) => (
                <button
                  key={section.key}
                  type="button"
                  className={`top-section-tab ${topSection === section.key ? 'active' : ''}`}
                  onClick={() => switchTopSection(section.key)}
                >
                  <strong>{section.title}</strong>
                  <span>{section.subtitle}</span>
                </button>
              ))}
            </div>
            {activeSectionMeta && (
              <p className="section-desc">{activeSectionMeta.description}</p>
            )}
            <h2 className="submenu-heading">
              {topSection === 'account' ? 'Accounting modules' : 'Admin modules'}
            </h2>
            <div className="menu-grid">
              {sectionItems.map((item) => (
                <button
                  key={item.key}
                  type="button"
                  className={`menu-btn ${activeMenu === item.key ? 'active' : ''} ${item.ready === false ? 'menu-btn-soon' : ''}`}
                  onClick={() => setActiveMenu(item.key)}
                >
                  <strong>
                    {item.title}
                    {item.ready === false && <em className="soon-badge"> soon</em>}
                  </strong>
                  <span>{item.subtitle}</span>
                </button>
              ))}
            </div>
          </section>

          {renderActivePage()}
        </main>
      )}
    </div>
  );
}

export default App;
