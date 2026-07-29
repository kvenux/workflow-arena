from typing import Any, Dict, List, Optional, Tuple

import pytest
from sqlalchemy import Column, Integer
from sqlalchemy.orm import RelationshipProperty
from sqlmodel import Field, Relationship, SQLModel


@pytest.mark.parametrize(
    "option,value",
    [
        ("primary_key", True),
        ("primary_key", False),
        ("foreign_key", "team.id"),
        ("foreign_key", None),
        ("unique", True),
        ("unique", False),
        ("nullable", True),
        ("nullable", False),
        ("index", True),
        ("index", False),
        ("sa_column_args", []),
        ("sa_column_kwargs", {}),
    ],
)
def test_field_rejects_options_with_sa_column(
    option: str, value: Any
) -> None:
    with pytest.raises(
        RuntimeError,
        match=f"Passing {option} is not supported when also passing a sa_column",
    ):
        Field(sa_column=Column(Integer), **{option: value})


@pytest.mark.parametrize(
    "option,value",
    [
        ("back_populates", "team"),
        ("link_model", object),
        ("sa_relationship_args", []),
        ("sa_relationship_kwargs", {}),
    ],
)
def test_relationship_rejects_options_with_sa_relationship(
    option: str, value: Any
) -> None:
    with pytest.raises(
        RuntimeError,
        match=(
            f"Passing {option} is not supported when also passing a sa_relationship"
        ),
    ):
        Relationship(
            sa_relationship=RelationshipProperty("Hero"), **{option: value}
        )


def test_sa_overrides_allow_compatible_declarations(clear_sqlmodel: Any) -> None:
    Field(primary_key=True, unique=False, nullable=False, index=True)
    Field(sa_column_args=[], sa_column_kwargs={})
    Field(sa_column=Column(Integer))
    Relationship(back_populates="team", sa_relationship_args=[])
    Relationship(sa_relationship=RelationshipProperty("Hero"))

    class Team(SQLModel, table=True):
        id: Optional[int] = Field(default=None, primary_key=True)
        heroes: List["Hero"] = Relationship(back_populates="team")  # noqa: F821

    class Hero(SQLModel, table=True):
        id: Optional[int] = Field(default=None, primary_key=True)
        team_id: Optional[int] = Field(default=None, foreign_key="team.id")
        team: Optional[Team] = Relationship(back_populates="heroes")

    assert Team.__table__.c.id.primary_key
    assert Hero.__table__.c.team_id.foreign_keys
