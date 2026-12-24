(() => {
    const { post, element, button, table, openModal, closeModal } = JobUI;

    const jobList = document.getElementById('job-list');
    const section = document.getElementById('job-management');
    const list = document.getElementById('job-management-list');
    const search = document.getElementById('jobManagementSearch');
    const modal = document.getElementById('renamejob');
    const title = document.getElementById('renamejob-title');
    const body = document.getElementById('renamejob-body');
    const footer = document.getElementById('renamejob-footer');

    let jobs = [];
    let limits = { maxName: 20, maxLabel: 50 };
    let current = null;
    let isBusy = false;

    const note = text => element('div', { className: 'job-window-status', textContent: text });
    const heading = text => element('h2', { textContent: text });
    const plural = (count, word) => `${count} ${word}${count === 1 ? '' : 's'}`;

    const show = (text, content, actions) => {
        title.textContent = text;
        body.replaceChildren(...content);
        footer.replaceChildren(...actions);
        modal.querySelector('.modal-content').scrollTop = 0;
    };

    const renderList = () => {
        const filter = search.value.trim().toLowerCase();
        const visible = jobs.filter(job => `${job.label} ${job.name}`.toLowerCase().includes(filter));

        list.replaceChildren(visible.length
            ? table(['Job Label', 'Job Identifier', 'Ranks', 'Members', 'Action'], visible.map(job => [
                job.label,
                job.name,
                job.grades,
                job.members,
                button('Rename Job', () => openEditor(job.name))
            ]))
            : note('No job found'));
    };

    const loadJobs = async () => {
        const result = await post('getJobManagement');
        if (!result) {
            return false;
        }
        jobs = result.jobs;
        limits = { maxName: result.maxName, maxLabel: result.maxLabel };
        renderList();
        return true;
    };

    const openSection = async () => {
        search.value = '';
        if (await loadJobs()) {
            jobList.style.display = 'none';
            section.style.display = 'block';
        }
    };

    const closeSection = () => {
        section.style.display = 'none';
        jobList.style.display = 'block';
    };

    const lockedField = ({ label, editLabel, value, maxLength, isFixed, onchange }) => {
        const error = element('div', { className: 'rename-error' });
        const input = element('input', { type: 'text', value, maxLength, disabled: true, spellcheck: false });
        const edit = button(editLabel, () => {
            input.disabled = false;
            edit.disabled = true;
            input.focus();
            input.select();
        });
        edit.disabled = isFixed;

        const setError = text => {
            error.textContent = text;
            input.style.borderColor = text ? '#f44336' : '';
            input.style.outline = text ? '1px solid #f44336' : '';
        };

        input.addEventListener('input', () => {
            setError('');
            onchange();
        });

        return {
            input,
            setError,
            unlock: () => {
                input.disabled = false;
                edit.disabled = true;
            },
            node: element('div', { className: 'input-group' },
                element('label', { textContent: label }),
                element('div', { className: 'rename-field' }, input, edit),
                error)
        };
    };

    const cleanName = value => value.trim().toLowerCase();

    const renderEditor = (draft = {}, problem = null) => {
        const { job } = current;
        const name = draft.name ?? job.name;
        const label = draft.label ?? job.label;
        const failure = element('div', { className: 'rename-error' });

        const read = () => ({
            name: nameField.input.value === job.name ? job.name : cleanName(nameField.input.value),
            label: labelField.input.value === job.label ? job.label : labelField.input.value.trim()
        });

        const refresh = () => {
            const values = read();
            failure.textContent = '';
            saveButton.disabled = values.name === job.name && values.label === job.label;
        };

        const labelField = lockedField({ label: 'Job Label', editLabel: 'Edit Job Label', value: label, maxLength: limits.maxLabel, onchange: refresh });
        const nameField = lockedField({ label: 'Job Identifier', editLabel: 'Edit Job Identifier', value: name, maxLength: Math.max(limits.maxName, job.name.length), isFixed: job.isFixed, onchange: refresh });
        const saveButton = button('Save Changes', () => check(read()));

        if (label !== job.label) {
            labelField.unlock();
        }
        if (name !== job.name) {
            nameField.unlock();
        }

        show(`Rename Job: ${job.label}`, [
            labelField.node,
            nameField.node,
            note(job.isFixed
                ? 'ESX needs this identifier, so only the label can be changed.'
                : `The identifier can have lowercase letters, numbers and _, up to ${limits.maxName} characters. Players only see the label.`),
            failure
        ], [button('Cancel Changes', () => closeModal(modal)), saveButton]);
        refresh();

        if (problem) {
            const target = { label: labelField, name: nameField }[problem.field];
            if (target) {
                target.unlock();
                target.setError(problem.message);
                target.input.focus();
            } else {
                failure.textContent = problem.message;
            }
        }
    };

    const run = async (text, name, data) => {
        const editor = current;
        isBusy = true;
        [...footer.children, ...body.querySelectorAll('input, button')].forEach(node => {
            node.disabled = true;
        });
        footer.prepend(element('div', { className: 'rename-progress', textContent: text }));

        try {
            const result = await post(name, { jobName: editor.job.name, ...data });
            return current === editor ? result : null;
        } catch {
            return current === editor ? { error: { message: 'The server did not answer. Check the server console before you try again.' } } : null;
        } finally {
            isBusy = false;
        }
    };

    const check = async draft => {
        const result = await run('Checking the database and all scripts...', 'checkJobRename', draft);
        if (result && result.error) {
            renderEditor(draft, result.error);
        } else if (result) {
            renderConfirmation(draft, result);
        } else if (current) {
            renderEditor(draft);
        }
    };

    const getManualWork = result => {
        if (!result.isRenamed) {
            return [];
        }

        const nodes = [];
        const { lines, total, unchecked, seededBy } = result.scripts;

        if (total) {
            nodes.push(
                heading('Scripts that use the old identifier'),
                note(`These files belong to other resources and are never changed automatically. Check each line and replace "${result.old}" where it means the job.`),
                element('div', { className: 'settings-scroll' }, table(['File', 'Text'], lines.map(line => [`${line.resource}/${line.file}${line.line ? `:${line.line}` : ''}`, line.text]))),
            );
            if (total > lines.length) {
                nodes.push(note(`${plural(total - lines.length, 'more line')} in these resources`));
            }
        }
        if (result.records.length) {
            nodes.push(
                heading('Other records that mention the old identifier'),
                note('It is not certain that these are job references, so they are not changed.'),
                table(['Table', 'Rows'], result.records.map(record => [record.name, record.rows]))
            );
        }
        seededBy.forEach(resource => nodes.push(
            note(`${resource} adds its default job "${result.old}" again each time the server starts. That job will be empty. Stop ${resource} if you no longer need it.`)
        ));
        if (unchecked.length) {
            nodes.push(note(`Could not read all files (encrypted, or not listed): ${unchecked.join(', ')}`));
        }
        if (result.skipped.length) {
            nodes.push(note(`Tables that are too large to search for other mentions: ${result.skipped.join(', ')}`));
        }
        return nodes;
    };

    const getChanges = (result, before, after) => table(['', before, after], [
        ...(result.isRelabeled ? [['Job Label', result.oldLabel, result.label]] : []),
        ...(result.isRenamed ? [['Job Identifier', result.old, result.name]] : [])
    ]);

    const getTables = result => element('div', { className: 'settings-scroll' }, table(['Table', 'Rows'],
        result.tables.map(entry => [entry.detected ? `${entry.name} (other script)` : entry.name, entry.rows])));

    const renderConfirmation = (draft, result) => {
        const content = [
            getChanges(result, 'Now', 'New'),
            note(`${plural(result.members, 'player')} with this job, ${result.online} online. Ranks, permissions, duty and blip settings stay the same.`)
        ];
        if (result.isRenamed) {
            content.push(heading('Records that will be updated'), getTables(result), ...getManualWork(result));
        }

        show('Confirm Changes', content, [
            button('Back', () => renderEditor(draft)),
            button('Confirm Changes', () => apply(draft, result), 'danger')
        ]);
    };

    const renderResult = result => {
        const content = [getChanges(result, 'Before', 'Now'), note('The changes are saved and active for everyone.')];

        if (result.missing) {
            content.push(note(`${plural(result.missing, 'online player')} could not be updated and must reconnect.`));
        }
        if (result.restarts.length) {
            content.push(note(`Restart to load the new identifier: ${result.restarts.join(', ')}`));
        }
        if (result.isRenamed && result.tables.some(entry => entry.detected)) {
            content.push(note('Tables of other scripts were updated too. Restart the server once so these scripts load the new identifier.'));
        }
        if (result.remaining.length) {
            content.push(heading('Records that still use the old identifier'), table(['Table', 'Rows'], result.remaining.map(entry => [entry.name, entry.rows])));
        }
        content.push(...getManualWork(result));

        show('Job Renamed', content, [button('Close', () => closeModal(modal))]);
    };

    const apply = async (draft, checked) => {
        const result = await run('Saving...', 'applyJobRename', { name: checked.name, label: checked.label });
        if (result && result.isDone) {
            current.job = { ...current.job, name: result.name, label: result.label };
            renderResult(result);
        } else if (current) {
            renderEditor(draft, result && result.error);
        }
    };

    const openEditor = async name => {
        if (isBusy || !await loadJobs()) {
            return;
        }
        const job = jobs.find(entry => entry.name === name);
        if (job) {
            current = { job };
            renderEditor();
            openModal(modal);
        }
    };

    window.addEventListener('message', ({ data }) => {
        if (data.action === 'open') {
            section.style.display = 'none';
        } else if (data.action === 'close') {
            closeModal(modal);
        } else if (data.type === 'jobRenamed' || data.type === 'jobsList') {
            if (section.style.display === 'block') {
                loadJobs();
            }
        }
    });

    window.addEventListener('message', ({ data }) => {
        if (data.type !== 'jobRenamed' || data.oldName === data.newName) {
            return;
        }

        const { oldName, newName } = data;
        document.querySelectorAll('[data-job-name]').forEach(node => {
            if (node.dataset.jobName === oldName) {
                node.dataset.jobName = newName;
            }
        });

        const editor = document.getElementById('EditJob');
        if (editor.dataset.jobName === newName) {
            document.getElementById('EditJobTitle').textContent = `Ranks for: ${newName}`;
            if (editor.style.display === 'flex') {
                post('getJobGrades', { jobName: newName });
            }
        }

        const garages = document.getElementById('allmarkers-title');
        if (garages.dataset.jobName === newName) {
            garages.textContent = `Manage garages for: ${newName}`;
        }

        const rank = document.getElementById('selectedJobName');
        if (rank.textContent === oldName) {
            rank.textContent = newName;
        }
    });

    document.getElementById('openjobmanagement').addEventListener('click', openSection);
    document.getElementById('closejobmanagement').addEventListener('click', closeSection);
    document.getElementById('renamejobbutton').addEventListener('click', () => openEditor(document.getElementById('EditJob').dataset.jobName));
    document.getElementById('renamejobclose').addEventListener('click', () => closeModal(modal));
    search.addEventListener('input', renderList);
})();
