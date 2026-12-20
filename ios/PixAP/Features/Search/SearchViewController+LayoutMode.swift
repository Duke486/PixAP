import UIKit

extension SearchViewController {
    func makeSuggestionTableView(isPad pad: Bool) -> UITableView {
        let tv = UITableView(frame: .zero, style: pad ? .plain : .insetGrouped)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.backgroundColor = pad ? .clear : .pixapGroupedBackground
        tv.dataSource = self
        tv.delegate = self
        tv.rowHeight = pad ? 46 : UITableView.automaticDimension
        tv.estimatedRowHeight = 46
        tv.sectionHeaderTopPadding = 0
        tv.keyboardDismissMode = .onDrag
        tv.contentInsetAdjustmentBehavior = .never
        if pad {
            tv.separatorInset = UIEdgeInsets(top: 0, left: 50, bottom: 0, right: 16)
        }
        return tv
    }

    func installModeHierarchy(isPad pad: Bool) {
        NSLayoutConstraint.deactivate(modeLayoutConstraints)
        NSLayoutConstraint.deactivate(searchRowModeConstraints)
        modeLayoutConstraints.removeAll()
        searchRowModeConstraints.removeAll()

        phoneTitleTopConstraint = nil
        searchRowTopConstraint = nil
        phoneCancelWidthConstraint = nil
        phoneCancelLeadingConstraint = nil
        padTableHeightConstraint = nil
        padPopoverVisible = false

        tableView.removeFromSuperview()
        phoneTitleLabel.removeFromSuperview()
        phoneCancelButton.removeFromSuperview()
        padDismissBackdrop.removeFromSuperview()
        padPopoverCard.removeFromSuperview()
        searchRowContainer.removeFromSuperview()

        let spacing: CGFloat = pad ? 12 : 8
        waterfall.columnSpacing = spacing
        waterfall.rowSpacing = spacing
        waterfall.sectionInsets = UIEdgeInsets(top: 6, left: pad ? 14 : 12, bottom: 20, right: pad ? 14 : 12)
        errorStateTopConstraint?.constant = pad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight

        tableView = makeSuggestionTableView(isPad: pad)
        let safe = view.safeAreaLayoutGuide

        if pad {
            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
            collectionView.isHidden = false
            collectionView.alpha = 1

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(searchRowContainer)

            let preferredWidth = searchRowContainer.widthAnchor.constraint(equalToConstant: 520)
            preferredWidth.priority = .defaultHigh
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            padTableHeightConstraint = dynamicTableHeight

            modeLayoutConstraints = [
                searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
                searchRowContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                searchRowContainer.heightAnchor.constraint(equalToConstant: 48),
                preferredWidth,
                searchRowContainer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),

                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: searchRowContainer.bottomAnchor, constant: 10),
                padPopoverCard.centerXAnchor.constraint(equalTo: searchRowContainer.centerXAnchor),
                padPopoverCard.widthAnchor.constraint(equalTo: searchRowContainer.widthAnchor),
                padPopoverCard.heightAnchor.constraint(lessThanOrEqualToConstant: 420),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -16),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.contentView.topAnchor, constant: 6),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.contentView.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.contentView.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.contentView.bottomAnchor, constant: -6),
                dynamicTableHeight,
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        } else {
            phoneCancelButton.alpha = 0
            phoneCancelButton.isHidden = true
            searchRowContainer.addSubview(phoneCancelButton)

            let cancelWidth = phoneCancelButton.widthAnchor.constraint(equalToConstant: 0)
            let cancelLead = phoneCancelButton.leadingAnchor.constraint(equalTo: searchCapsule.trailingAnchor, constant: 0)
            phoneCancelWidthConstraint = cancelWidth
            phoneCancelLeadingConstraint = cancelLead

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cancelLead,
                phoneCancelButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                phoneCancelButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                phoneCancelButton.heightAnchor.constraint(equalToConstant: 42),
                cancelWidth,
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            tableView.isHidden = true
            tableView.alpha = 0
            collectionView.isHidden = false
            collectionView.alpha = 1
            phoneTitleLabel.alpha = 1
            view.addSubview(tableView)
            view.addSubview(phoneTitleLabel)
            view.addSubview(searchRowContainer)

            let titleTop = phoneTitleLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneTitleExpandedTop)
            let rowTop = searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneCapsuleExpandedTop)
            phoneTitleTopConstraint = titleTop
            searchRowTopConstraint = rowTop

            modeLayoutConstraints = [
                tableView.topAnchor.constraint(equalTo: view.topAnchor),
                tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

                titleTop,
                phoneTitleLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
                phoneTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),

                rowTop,
                searchRowContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
                searchRowContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
                searchRowContainer.heightAnchor.constraint(equalToConstant: 44),
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        }
    }

    func switchLayoutMode(to nextPad: Bool) {
        if isSearching {
            endSearchEditing()
            setSearching(false)
        }
        appliedPadLayout = nextPad
        installModeHierarchy(isPad: nextPad)
        applyLocalizedChromeToViews()
        applyContentInsets()
        waterfall.invalidateLayout()
        collectionView.reloadData()
    }
}
